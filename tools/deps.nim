## Dependency tool for parseSSVIB: the stand-in for Atlas where Atlas must not touch the checkouts.
##
## `atlas.lock` is the source of truth. This tool reads it and keeps `deps/` and
## `nim.cfg` in line with it. It only changes the lock when you run `add` or `regen`.
## It never runs Atlas, and it **never touches a bind-mounted dependency**: a directory
## that is a mount point of this process, such as a working copy with uncommitted work.
## A symbolic link in `deps/` is somebody's repository too: `sync` leaves it alone.
##
## Usage, from the repository root (or with `--root:DIR` for another Atlas project):
##
##   nim r tools/deps.nim status   # each lock entry: locked vs checked-out commit, mounts, dirt
##   nim r tools/deps.nim sync     # clone or check out each unmounted entry at its locked commit
##   nim r tools/deps.nim check    # nim.cfg matches the lock, paths exist, nimble copy current,
##                                 # every `requires` locked (transitively), every entry required;
##                                 # names each checkout that is not at its locked commit (no failure:
##                                 # a merge that moves the lock is checked before anybody can sync)
##   nim r tools/deps.nim regen    # rewrite nim.cfg's Atlas section and the lock's copies of both files
##   nim r tools/deps.nim add <git-url> [--ref:TAG|COMMIT] [--dir:NAME] [--path:SUBDIR] [--dry]
##
## `add` clones the package into `deps/`, pins its commit in the lock, adds its
## module path to the lock and `nim.cfg`, and lists the package's own `requires`
## that the lock does not have yet. Add those the same way (Atlas would have
## resolved them for you; here you choose each version). It clones into a
## temporary `deps/.NAME.adding` and renames it into place only when the clone
## and checkout worked. A directory left by an interrupted `add` (in place, no
## lock entry) is reused by the same `add` when its origin is the same URL and
## it has no local changes; anything else there is refused, untouched.
##
## Paths written to `nim.cfg` and the lock always use `/`, on every OS: Nim
## reads `\` in a quoted `nim.cfg` string as an escape and stops parsing.
##
## In both `nim.cfg` and the lock's copy, Atlas marks must be absent or form one
## begin/end pair in that order. `check` reports marks by line in `nim.cfg` and by
## array entry in the lock's copy. It suggests `regen` for a stale nimble copy only
## when both sets of marks are valid.
## `regen` and `add` refuse misplaced marks before writing or cloning. `add --dry` skips
## this check.
##
## `deps.unused` (in the root, tracked; optional) names requirements of LOCKED
## packages that this project never builds, such as a GUI library's other
## backends. `check` does not ask the lock for them. One per line, as the
## package's nimble file writes the target (name or URL), with the reason:
##
##   imguin nimgl        # we draw with SDL3 only
##
## A line that no longer matches a requirement of that locked package fails
## `check`, and so does one whose requirement is in the lock after all. The
## project's own `requires` are never excused.

import std/[algorithm, json, os, osproc, parseopt, sequtils, strutils]

const
  lockName = "atlas.lock"
  cfgName = "nim.cfg"
  beginMark = "############# begin Atlas config section ##########"
  endMark = "############# end Atlas config section   ##########"
  emptySection = [beginMark, "--noNimblePath", endMark, ""]

type Ctx = object
  root: string ## absolute project root
  lock: JsonNode
  mounts: seq[string] ## absolute mount points of this process

proc fail(msg: string) {.noreturn.} =
  stderr.writeLine "deps: ", msg
  quit 1

proc git(args: varargs[string]): tuple[output: string, code: int] =
  ## Runs git, binding checkout commands to their own .git, and returns the output and exit code.
  let scope =
    if args[0] == "-C":
      @["--git-dir=" & (args[1] / ".git"), "--work-tree=" & args[1]]
    else:
      @[]
  let cmd = "git " & (scope & args.toSeq).mapIt(quoteShell(it)).join(" ")
  let (output, code) = execCmdEx(cmd)
  (output.strip, code)

proc gitOrFail(args: varargs[string]): string =
  let (output, code) = git(args)
  if code != 0:
    fail "git " & args.toSeq.join(" ") & " failed:\n" & output
  output

proc readMounts(): seq[string] =
  ## Mount points from /proc/self/mountinfo (Linux); empty elsewhere.
  if fileExists("/proc/self/mountinfo"):
    for line in lines("/proc/self/mountinfo"):
      let fields = line.split(' ')
      if fields.len > 4:
        result.add fields[4].replace("\\040", " ")

func slashed(p: string): string =
  ## `p` with `/` separators, as nim.cfg and the lock need them on every OS.
  p.replace('\\', '/')

proc isMounted(c: Ctx, dir: string): bool =
  (c.root / dir).normalizedPath in c.mounts

proc isRepo(dir: string): bool =
  ## A checkout with a `.git` of its own; a copy without one has no commit to compare.
  dirExists(dir / ".git") or fileExists(dir / ".git")

proc isDangling(path: string): bool =
  symlinkExists(path) and not dirExists(path)

proc dirOf(item: JsonNode): string =
  ## The entry's checkout directory, relative to the project root.
  item["dir"].getStr.replace("$deps", "deps")

proc loadLock(root: string): JsonNode =
  let path = root / lockName
  if not fileExists(path):
    fail "no " & path
  result = parseFile(path)
  if not result.hasKey("items"):
    result["items"] = newJObject()
  if not result.hasKey("nimcfg"):
    result["nimcfg"] = %emptySection

proc saveLock(c: Ctx) =
  writeFile(c.root / lockName, c.lock.pretty(2))

proc cfgLines(c: Ctx): seq[string] =
  ## The Atlas section in the lock's copy of nim.cfg, markers included. The copy is the
  ## whole file, as Atlas pins it: `atlas rep` puts it in nim.cfg's place, so a line kept
  ## only in nim.cfg is lost there. An older lock holds the section alone; Atlas pins a
  ## nim.cfg that has no section as it is, and then the section is an empty one.
  let all = c.lock["nimcfg"].getElems.mapIt(it.getStr)
  let first = all.find(beginMark)
  if first < 0:
    return @emptySection
  for line in all[first .. ^1]:
    result.add line
    if line == endMark:
      break
  result.add ""

proc pathLines(c: Ctx): seq[string] =
  c.cfgLines.filterIt(it.startsWith("--path:"))

proc setPathLines(c: var Ctx, paths: seq[string]) =
  ## Rebuilds the lock's nimcfg from `paths` (sorted, as Atlas writes them). What else the
  ## section holds stays, such as the define of a feature.
  let others = c.cfgLines.filterIt(
    it.len > 0 and it notin [beginMark, "--noNimblePath", endMark] and
      not it.startsWith("--path:")
  )
  var lines = @[beginMark, "--noNimblePath"]
  lines.add paths.deduplicate.sorted
  lines.add others
  lines.add [endMark, ""]
  c.lock["nimcfg"] = %lines

proc cfgSection(c: Ctx): seq[string] =
  ## The Atlas section currently in nim.cfg, markers included.
  let path = c.root / cfgName
  if not fileExists(path):
    return
  var inside = false
  for line in lines(path):
    if line == beginMark:
      inside = true
    if inside:
      result.add line
    if inside and line == endMark:
      break
  result.add ""

proc writeCfg(c: Ctx) =
  ## Replaces nim.cfg's Atlas section with the lock's; keeps everything else.
  let path = c.root / cfgName
  let section = c.cfgLines.join("\n")
  var before, after: seq[string]
  var state = 0 # 0 before the section, 1 inside, 2 after
  if fileExists(path):
    for line in lines(path):
      case state
      of 0:
        if line == beginMark:
          state = 1
        else:
          before.add line
      of 1:
        if line == endMark:
          state = 2
      else:
        after.add line
  var text = ""
  if before.len > 0:
    text.add before.join("\n") & "\n"
  text.add section
  if after.len > 0:
    text.add after.join("\n") & "\n"
  writeFile(path, text)

proc wholeCfg(c: Ctx): seq[string] =
  ## Every line of nim.cfg, as Atlas pins them.
  if fileExists(c.root / cfgName):
    result = readFile(c.root / cfgName).splitLines

proc nimbleFile(root: string): string =
  for kind, f in walkDir(root):
    if kind in {pcFile, pcLinkToFile} and f.endsWith(".nimble"):
      return f

proc ownNimble(c: Ctx): string =
  ## The project's nimble file: the one the lock records when it records one (whether or not
  ## it exists: another nimble file does not stand in for it), else the one in the root.
  let recorded = c.lock{"nimbleFile", "filename"}.getStr
  if recorded.len > 0:
    c.root / recorded
  else:
    nimbleFile(c.root)

type Requirement = object
  text: string ## the quoted string, e.g. "winim >= 3.9 [extras]"
  feature: string ## the `feature "name":` block it is in; "" when unconditional

proc requirementsOf(nimble: string): seq[Requirement] =
  ## Every `requires` string of a nimble file, with the feature block it is in. Lists that go
  ## on over lines (a trailing comma, an open parenthesis) keep going over blank and
  ## comment-only lines; `#` comments and `#[ ]#` blocks (nested, over lines) are skipped.
  if nimble.len == 0 or not fileExists(nimble):
    return
  var
    inRequires = false
    depth = 0 # open parentheses of the current requires
    blockDepth = 0 # open #[ ]# comments
    feature = ""
    featureIndent = -1 # the indent of the `feature` line whose block we are in
  for raw in lines(nimble):
    var code = "" # the line without comments; each string as ""
    var strs: seq[string]
    var cur = ""
    var inString = false
    var i = 0
    while i < raw.len:
      let ch = raw[i]
      if blockDepth > 0:
        if raw.continuesWith("]#", i):
          dec blockDepth
          inc i, 2
        elif raw.continuesWith("#[", i):
          inc blockDepth
          inc i, 2
        else:
          inc i
        continue
      if inString:
        if ch == '\\' and i + 1 < raw.len:
          cur.add raw[i + 1]
          inc i, 2
          continue
        if ch == '"':
          inString = false
          strs.add cur
          cur = ""
          code.add '"'
        else:
          cur.add ch
        inc i
        continue
      if ch == '"':
        inString = true
        code.add '"'
      elif ch == '#':
        if raw.continuesWith("#[", i):
          inc blockDepth
          inc i, 2
          continue
        if raw.continuesWith("##[", i):
          inc blockDepth
          inc i, 3
          continue
        break # a line comment
      else:
        code.add ch
      inc i
    let line = code.strip
    if line.len == 0:
      continue # blank or only comment: changes nothing
    let indent = code.len - code.strip(trailing = false).len
    if featureIndent >= 0 and indent <= featureIndent:
      feature = ""
      featureIndent = -1
    if line.startsWith("feature") and line.endsWith(":"):
      feature =
        if strs.len > 0:
          strs[0]
        else:
          "?"
      featureIndent = indent
      inRequires = false
      continue
    if not inRequires and line.startsWith("requires"):
      inRequires = true
      depth = 0
    if inRequires:
      for t in strs:
        result.add Requirement(text: t, feature: feature)
      depth += line.count('(') - line.count(')')
      inRequires = depth > 0 or line.endsWith(",")

proc featuresOf(req: string): seq[string] =
  ## The features a requirement selects: "winim >= 3.9 [extras, gui]" → extras, gui.
  let a = req.find('[')
  let b = req.find(']', a + 1)
  if a >= 0 and b > a:
    for f in req[a + 1 ..< b].split(','):
      if f.strip.len > 0:
        result.add f.strip

func aliasEnd(t: string): int =
  ## The `:` of a forge alias ("gh:owner/name"), else -1.
  let c = t.find(':')
  if c > 0 and "://" notin t and not t.startsWith("git@") and
      t[0 ..< c].allCharsInSet(Letters): c else: -1

func isUrl(target: string): bool =
  "://" in target or target.startsWith("git@") or target.aliasEnd > 0

proc targetOf(req: string): string =
  ## What a requirement names, without its version, pin or features: "https://github.com/a/foo
  ## >= 1.0" → the URL; "bar#head" → "bar"; "git@github.com:a/foo" and "gh:a/foo" stay whole.
  ## A tilde in a path such as "RUNNER~1" stays in the target.
  result = req.strip
  let tildeVersion = result.find("~=")
  var stops = {' ', '\t', '>', '<', '=', '#', '^', '['}
  if not result.isUrl:
    stops.incl '@'
  for i, ch in result:
    if ch in stops or i == tildeVersion:
      result.setLen(i)
      break

proc packageOf(req: string): string =
  ## The final component of a path or URL, or the package name in "bar#head".
  var name = targetOf(req).strip(chars = {'/', '\\'})
  if name.endsWith(".git"):
    name.setLen(name.len - 4)
  name.rsplit({'/', '\\', ':'}, maxsplit = 1)[^1]

proc pinOf(req: string): string =
  ## A full commit a requirement pins ("winim#<40 hex digits>"), lowercase; "" for none (a tag,
  ## a branch or #head is not a pin).
  let h = req.find('#')
  if h < 0:
    return
  var t = req[h + 1 .. ^1]
  for i, ch in t:
    if ch in Whitespace or ch == '[':
      t.setLen(i)
      break
  if t.len == 40 and t.allCharsInSet(HexDigits): t.toLowerAscii else: ""

const forges = [("gh", "github.com"), ("gl", "gitlab.com")] # Atlas's forge aliases

proc urlId(url: string): string =
  ## A repository URL as host/owner/name, so the https, ssh, git@ and gh: forms compare equal.
  ## An alias not known here keeps its `xx:` and so matches no lock URL.
  result = url.strip
  let a = result.aliasEnd
  if a > 0:
    let alias = result[0 ..< a].toLowerAscii
    var host = alias & ":"
    for (k, v) in forges:
      if k == alias:
        host = v & "/"
    result = host & result[a + 1 .. ^1]
  result = result.toLowerAscii
  for scheme in ["https://", "http://", "ssh://", "git://"]:
    if result.startsWith(scheme):
      result = result[scheme.len .. ^1]
  if result.startsWith("git@"):
    result = result[4 .. ^1]
    let colon = result.find(':')
    if colon > 0 and (result.find('/') < 0 or colon < result.find('/')):
      result[colon] = '/'
  result = result.strip(leading = false, chars = {'/'})
  if result.endsWith(".git"):
    result.setLen(result.len - 4)

func normName(s: string): string =
  ## Atlas-style directory name: lowercase, without a nim- prefix or -nim suffix.
  result = s.toLowerAscii
  for p in ["nim-", "nim_"]:
    if result.startsWith(p) and result.len > p.len:
      result = result[p.len .. ^1]
  for p in ["-nim", "_nim", ".nim"]:
    if result.endsWith(p) and result.len > p.len:
      result.setLen(result.len - p.len)

proc lockKeyOf(c: Ctx, req: string): string =
  ## The lock entry a requirement names; "" when none does. A URL must be the locked URL
  ## (owner included: another owner's fork is another package); a bare name matches an entry's
  ## key, URL name or directory.
  let target = targetOf(req)
  if target.isUrl:
    for key, item in c.lock["items"]:
      if urlId(item["url"].getStr) == urlId(target):
        return key
    return
  let want = packageOf(target).normName
  for key, item in c.lock["items"]:
    if key.normName == want or packageOf(item["url"].getStr).normName == want or
        item.dirOf.lastPathPart.normName == want:
      return key

proc isLocked(c: Ctx, req: string): bool =
  c.lockKeyOf(req).len > 0

proc isNim(req: string): bool =
  ## The compiler itself: only the bare name ("nim >= 2.0"), not a repository called nim.
  let t = targetOf(req)
  not t.isUrl and t.toLowerAscii == "nim"

const unusedName = "deps.unused"

type Unused = object
  pkg, target, text: string
    ## the locked package, the requirement's target, the line as written
  line: int
  hit: bool ## matched a requirement in this check

proc loadUnused(c: Ctx): seq[Unused] =
  ## The lines of `deps.unused`: `<locked package> <requirement target>  # why`.
  let f = c.root / unusedName
  if not fileExists(f):
    return
  var n = 0
  for raw in readFile(f).splitLines:
    inc n
    let parts = raw.split('#', maxsplit = 1)[0].splitWhitespace
    if parts.len == 0:
      continue
    if parts.len != 2:
      fail unusedName & " line " & $n & ": want `<package> <requirement>  # why`, got: " &
        raw.strip
    result.add Unused(pkg: parts[0], target: parts[1], text: raw.strip, line: n)

proc sameTarget(a, b: string): bool =
  ## Two requirements name the same package: URLs by host/owner/name, names Atlas-style.
  let (ta, tb) = (targetOf(a), targetOf(b))
  if ta.isUrl and tb.isUrl:
    urlId(ta) == urlId(tb)
  elif ta.isUrl or tb.isUrl:
    false
  else:
    packageOf(ta).normName == packageOf(tb).normName

proc unusedFor(unused: seq[Unused], owner, req: string): int =
  ## The deps.unused line excusing `owner`'s requirement `req`; -1 for none (and always for
  ## the project's own requirements: owner "").
  if owner.len == 0:
    return -1
  for i, u in unused:
    if u.pkg.normName == owner.normName and sameTarget(u.target, req):
      return i
  -1

proc requiresAgree(c: Ctx): bool =
  ## The nimble file's `requires` and the lock agree: every requirement is locked (a locked
  ## package's own too, with the features asked of it), an explicit commit pin is the locked
  ## commit, and every lock entry is required. Prints every problem.
  var ok = true
  let own = c.ownNimble
  if own.len == 0:
    return true
  if not fileExists(own):
    echo "the lock records ",
      own.lastPathPart, " but there is no such file: its requires ",
      "cannot be checked (restore it; after a rename, deps regen)"
    return false
  var done: seq[(string, string)]
    # (lock key, feature) whose requirements were read; "" = none
  var todo: seq[(string, seq[string])]
  var unused = c.loadUnused
  var excused = 0
  proc need(who, owner: string, reqs: seq[Requirement]) =
    ## `owner`: the lock key of the package whose requirements these are; "" for the project.
    for r in reqs:
      if r.text.isNim:
        continue
      let key = c.lockKeyOf(r.text)
      let u = unused.unusedFor(owner, r.text)
      if u >= 0:
        unused[u].hit = true
        if key.len > 0:
          echo unusedName,
            " line ",
            unused[u].line,
            " (",
            unused[u].text,
            "): ",
            key,
            " is in the lock after all: remove the line"
          ok = false
      if key.len == 0:
        if u >= 0:
          inc excused
          continue
        echo who,
          " requires ",
          r.text,
          " but the lock has no ",
          targetOf(r.text),
          (
            if owner.len > 0:
            " (fix: deps add <git-url> --ref:<tag>, or if this project never " &
              "builds it, a line `" & owner & " " & targetOf(r.text) & "  # why` in " &
              unusedName & ")"
            else: " (fix: deps add <git-url> --ref:<tag>)"
          )
        ok = false
        continue
      let pin = pinOf(r.text)
      let locked = c.lock["items"][key]["commit"].getStr.toLowerAscii
      if pin.len > 0 and pin != locked:
        echo who,
          " requires ", r.text, " but the lock has ", key, " at ", locked,
          " (fix: move the lock to that commit and deps sync, or change the requirement)"
        ok = false
      todo.add (key, @[""] & featuresOf(r.text))

  need(own.lastPathPart, "", requirementsOf(own).filterIt(it.feature.len == 0))
  var unread = false # a locked checkout is missing: its requirements are unknown
  while todo.len > 0:
    let (key, features) = todo.pop
    let fresh = features.filterIt((key, it) notin done)
    if fresh.len == 0:
      continue
    for f in fresh:
      done.add (key, f)
    let dir = c.root / c.lock["items"][key].dirOf
    if not dirExists(dir):
      unread = true
      continue
    let theirs = nimbleFile(dir)
    need(
      key & " (" & theirs.lastPathPart & ")",
      key,
      requirementsOf(theirs).filterIt(it.feature in fresh),
    )
  if unread:
    return ok # "missing path" already failed; deps sync, then check again
  for u in unused:
    if not u.hit:
      echo unusedName,
        " line ", u.line, " (", u.text, "): ", u.pkg, " is not in the lock or ",
        "does not require ", u.target, ": remove the line"
      ok = false
  if excused > 0 and ok:
    echo "deps: ",
      excused, " requirement(s) of locked packages left out, as ", unusedName, " says"
  for key, item in c.lock["items"]:
    if not done.anyIt(it[0] == key):
      echo "entry ",
        key,
        " is in the lock but nothing requires it: add `requires \"",
        item["url"].getStr,
        " >= <version>\"` to ",
        own.lastPathPart,
        " if the code imports it, else remove it from the lock"
      ok = false
  ok

# ------------------------------------------------------------------ commands --

proc status(c: Ctx) =
  for key, item in c.lock["items"]:
    let dir = item.dirOf
    let abs = c.root / dir
    let linked = symlinkExists(abs) or symlinkExists(c.root / "deps")
    let locked = item["commit"].getStr
    var line =
      key.alignLeft(16) & " " & dir.alignLeft(24) & " lock " &
      locked[0 ..< min(10, locked.len)]
    if not isRepo(abs):
      line.add(
        if isDangling(abs):
          "  DANGLING LINK (remove it, then run sync)"
        else:
          "  MISSING (run sync)"
      )
    else:
      let (head, code) = git("-C", abs, "rev-parse", "HEAD")
      if code != 0:
        line.add "  git cannot say its commit: " & head
      else:
        line.add " head " & head[0 ..< 10]
        if c.isMounted(dir):
          let branch = git("-C", abs, "branch", "--show-current").output
          line.add "  [MOUNTED live repo" &
            (if branch.len > 0: ", branch " & branch else: "") & "]"
        elif head != locked:
          line.add(
            if linked:
              "  MISMATCH (a link: move it yourself)"
            else:
              "  MISMATCH (run sync)"
          )
        if git("-C", abs, "status", "--porcelain").output.len > 0:
          line.add "  [dirty]"
    if linked:
      line.add "  [LINK: sync leaves it]"
    echo line

proc requireLocalDeps(c: Ctx) =
  if symlinkExists(c.root / "deps"):
    fail "deps/ is a symbolic link: its checkouts are another tree's, and sync would move them. " &
      "Make it a folder of its own first"

proc sync(c: Ctx) =
  ## Puts every unmounted entry at its locked commit. Never discards local changes.
  c.requireLocalDeps
  for key, item in c.lock["items"]:
    let dir = item.dirOf
    let abs = c.root / dir
    let commit = item["commit"].getStr
    if c.isMounted(dir):
      echo "skip  ", key, ": ", dir, " is a bind mount (the real repository)"
      continue
    if symlinkExists(abs):
      if isDangling(abs):
        fail dir & " is a symbolic link that leads nowhere: remove it, then sync again"
      echo "skip  ", key, ": ", dir, " is a symbolic link (somebody's repository)"
      continue
    if not isRepo(abs):
      if dirExists(abs) and toSeq(walkDir(abs)).len > 0:
        fail dir & " exists, is not empty and is not a git checkout; move it away first"
      echo "clone ", key, " -> ", dir
      discard gitOrFail("clone", "-q", item["url"].getStr, abs)
    if git("-C", abs, "cat-file", "-e", commit & "^{commit}").code != 0:
      discard gitOrFail("-C", abs, "fetch", "-q", "--tags", "origin")
    let head = gitOrFail("-C", abs, "rev-parse", "HEAD")
    if head == commit:
      echo "ok    ", key
      continue
    if git("-C", abs, "status", "--porcelain").output.len > 0:
      fail dir &
        " has local changes and is not at the locked commit; commit or move them first"
    discard gitOrFail("-C", abs, "checkout", "-q", "--detach", commit)
    echo "moved ", key, " ", head[0 ..< 10], " -> ", commit[0 ..< 10]

proc nimbleCopyCurrent(c: Ctx): bool =
  let f = c.ownNimble
  if f.len == 0 or not fileExists(f) or not c.lock.hasKey("nimbleFile"):
    return true
  let copy = c.lock["nimbleFile"]["content"].getElems.mapIt(it.getStr)
  readFile(f).split('\n') == copy

func marksFault(lines: openArray[string], what, location: string): string =
  var marks: seq[int] = @[]
  for i, line in lines:
    if line == beginMark or line == endMark:
      marks.add i
  var valid = marks.len == 0
  if marks.len == 2:
    valid = lines[marks[0]] == beginMark and lines[marks[1]] == endMark
  if valid:
    result = ""
  else:
    let locations = marks.mapIt(location & " " & $(it + 1)).join(", ")
    result =
      what & " has Atlas marks at " & locations &
      ". Expected no Atlas marks or exactly one begin mark followed by one end mark."

proc check(c: Ctx): bool =
  ## True when the lock, nim.cfg and deps/ agree; prints every problem.
  let locked = c.lock["nimcfg"].getElems.mapIt(it.getStr)
  let cfg = c.wholeCfg
  result = true
  for fault in [
    marksFault(locked, "atlas.lock's nimcfg", "entry"), marksFault(cfg, cfgName, "line")
  ]:
    if fault.len > 0:
      echo fault
      result = false
  let marksValid = result
  if result:
    if c.cfgSection != c.cfgLines:
      echo "nim.cfg's Atlas section differs from the lock's nimcfg (fix: deps regen)"
      result = false
    elif cfg != locked:
      echo "nim.cfg differs from the lock's nimcfg outside the Atlas section, and `atlas rep`",
        " would put the lock's in its place (fix: deps regen)"
      result = false
  for p in c.pathLines:
    let dir = p["--path:".len .. ^1].strip(chars = {'"'})
    if '\\' in dir:
      echo "path ",
        dir,
        " uses \\ (Nim stops reading nim.cfg there): write it with / in the lock's nimcfg, then deps regen"
      result = false
    if not dirExists(c.root / dir):
      var fix = "deps sync"
      for _, item in c.lock["items"]:
        if (dir & "/").startsWith(item.dirOf & "/") and isDangling(c.root / item.dirOf):
          fix =
            "remove the link " & item.dirOf & ", which leads nowhere, then deps sync"
      echo "missing path ", dir, " (fix: ", fix, ")"
      result = false
  for key, item in c.lock["items"]:
    let dir = item.dirOf
    # Up to the end of the folder's name: deps/foobar is no line of deps/foo.
    if not c.pathLines.anyIt(
      it.startsWith("--path:\"" & dir & "\"") or it.startsWith("--path:\"" & dir & "/")
    ):
      echo "entry ", key, " (", dir, ") has no --path line"
      result = false
  if not c.nimbleCopyCurrent:
    echo "the lock's nimbleFile.content is stale",
      (if marksValid: " (fix: deps regen)" else: "")
    result = false
  if not c.requiresAgree:
    result = false
  var elsewhere, compared = 0
  for key, item in c.lock["items"]:
    let dir = item.dirOf
    if c.isMounted(dir) or not isRepo(c.root / dir):
      continue
    let (head, code) = git("-C", c.root / dir, "rev-parse", "HEAD")
    inc compared
    if code != 0:
      inc elsewhere
      echo "note: ", dir, ": git cannot say its commit: ", head
    elif cmpIgnoreCase(head, item["commit"].getStr) != 0:
      inc elsewhere
      echo "note: ",
        dir,
        " is at ",
        head[0 ..< min(10, head.len)],
        ", the lock says ",
        item["commit"].getStr[0 ..< min(10, item["commit"].getStr.len)],
        if symlinkExists(c.root / dir):
          " (a link: move it yourself)"
        else:
          " (deps sync)"
  if result:
    echo "deps: lock, nim.cfg, the paths and the nimble requires agree; ",
      compared - elsewhere,
      " of ",
      c.lock["items"].len,
      " checkouts seen at their locked commit"

proc readyCfg(c: Ctx) =
  ## Validate both copies before a rewrite can discard project lines. Restore a
  ## missing nim.cfg only from a sound lock copy.
  let locked = c.lock["nimcfg"].getElems.mapIt(it.getStr)
  let lockFault = marksFault(locked, "atlas.lock's nimcfg", "entry")
  if lockFault.len > 0:
    fail lockFault
  let path = c.root / cfgName
  # Blank, or a byte order mark alone, is no nim.cfg either.
  if c.wholeCfg.join.strip(chars = Whitespace + {'\xEF', '\xBB', '\xBF'}).len == 0:
    writeFile(path, locked.join("\n"))
    echo "deps: nim.cfg was missing or empty: it comes back from the lock's copy"
    return
  let fault = marksFault(c.wholeCfg, cfgName, "line")
  if fault.len > 0:
    fail fault
  for line in locked:
    if line.strip.len > 0 and line notin c.cfgLines and line notin c.wholeCfg:
      echo "deps: nim.cfg does not have this line, it leaves the lock's copy too: ",
        line

proc regen(c: var Ctx) =
  c.readyCfg
  c.writeCfg
  c.lock["nimcfg"] = %c.wholeCfg
  # The recorded nimble file, else the one there now (after a rename).
  let f =
    if fileExists(c.ownNimble):
      c.ownNimble
    else:
      nimbleFile(c.root)
  if f.len > 0:
    c.lock["nimbleFile"] =
      %*{"filename": f.lastPathPart, "content": readFile(f).split('\n')}
  c.saveLock
  echo "deps: rewrote nim.cfg's Atlas section and the lock's copies of nim.cfg and the nimble file"

proc add(c: var Ctx, url, gitRef, dirArg, pathArg: string, dry: bool) =
  let key = packageOf(url)
  if c.lock["items"].hasKey(key):
    fail key & " is already in the lock; edit its commit by hand, then deps sync"
  let name = (if dirArg.len > 0: dirArg else: key.normName).slashed.strip(chars = {'/'})
  let dir = "deps/" & name
  let abs = c.root / dir
  if c.isMounted(dir):
    fail dir & " is a bind mount"
  for other, item in c.lock["items"]:
    if cmpIgnoreCase(item.dirOf, dir) == 0:
      fail dir & " is the place of " & other &
        " in the lock: use another --dir:NAME. Nothing was changed"
  if not dry:
    c.requireLocalDeps
    if symlinkExists(abs):
      fail dir & " is a symbolic link (somebody's repository)"
    c.readyCfg
  var reused = false
  if dirExists(abs) and toSeq(walkDir(abs)).len > 0:
    # Left by an add that stopped before writing the lock? Reuse it only when it is
    # plainly that: a git checkout of this URL with no local changes. Never remove it.
    let isRepo = dirExists(abs / ".git") or fileExists(abs / ".git")
    let origin =
      if isRepo:
        git("-C", abs, "remote", "get-url", "origin").output
      else:
        ""
    let clean = isRepo and gitOrFail("-C", abs, "status", "--porcelain").len == 0
    if not (isRepo and origin == url and clean):
      fail dir & " already exists and is not in the lock" & (
        if not isRepo: " (not a git checkout)"
        elif origin != url: " (its origin is " & origin & ", not " & url & ")"
        else: " (it has local changes)"
      ) & ". Nothing was changed. Keep it with `mv " & dir & " " & dir &
        ".old`, or use another " & "--dir:NAME, then run this add again."
    reused = true
    echo "reuse ", dir, " (a clone of ", url, " not yet in the lock)"
  let tmp = c.root / "deps" / ("." & name & ".adding")
  # Where the package is read: a dry run leaves deps/NAME as it is, its commit too.
  let at = if dry and (not reused or gitRef.len > 0): tmp else: abs
  if not reused or at == tmp:
    # Clone beside the target and rename it into place only when everything worked, so a
    # failed clone or checkout leaves no half-made deps/NAME behind.
    if dirExists(tmp):
      removeDir(tmp) # our own leftover from an earlier failed add
    proc step(args: varargs[string]) =
      let (output, code) = git(args)
      if code != 0:
        removeDir(tmp)
        fail "git " & args.toSeq.join(" ") & " failed (nothing was changed):\n" & output

    step("clone", "-q", (if reused: abs else: url), tmp)
    if gitRef.len > 0:
      step("-C", tmp, "checkout", "-q", "--detach", gitRef)
    if not dry:
      moveDir(tmp, abs)
  elif gitRef.len > 0:
    discard gitOrFail("-C", abs, "checkout", "-q", "--detach", gitRef)
  let commit = gitOrFail("-C", at, "rev-parse", "HEAD")
  let tag = git("-C", at, "describe", "--tags", "--exact-match").output
  # Module root: --path, else the nimble srcDir, else src/ if it has modules, else the root.
  var sub = pathArg
  let nimble = nimbleFile(at)
  if sub.len == 0 and nimble.len > 0:
    for line in lines(nimble):
      let s = line.strip
      if s.startsWith("srcDir") and '=' in s:
        sub = s.split('=', 1)[1].strip.strip(chars = {'"'})
  if sub.len == 0 and toSeq(walkFiles(at / "src" / "*.nim")).len > 0:
    sub = "src"
  sub = sub.slashed.strip(chars = {'/'})
  let modPath =
    if sub.len > 0 and sub != ".":
      dir & "/" & sub
    else:
      dir
  echo "add   ",
    key,
    " @ ",
    commit[0 ..< 10],
    (if tag.len > 0 and not tag.startsWith("fatal"): " (" & tag & ")"
    else: ""),
    " -> ",
    dir,
    ", --path:\"",
    modPath,
    "\""
  var missing: seq[string]
  for r in requirementsOf(nimble):
    let req = r.text
    if r.feature.len > 0 or req.isNim:
      continue
    let pkg = packageOf(req)
    let itself =
      if targetOf(req).isUrl:
        urlId(targetOf(req)) == urlId(url)
      else:
        pkg.normName == key.normName
    if c.isLocked(req) or itself:
      echo "      requires ", req, "  (in the lock)"
    elif c.loadUnused.unusedFor(key, req) >= 0:
      echo "      requires ", req, "  (never built here: ", unusedName, ")"
    else:
      echo "      requires ", req, "  NOT IN THE LOCK"
      missing.add pkg
  if dry:
    if at == tmp:
      removeDir(tmp)
    echo "deps: dry run, nothing written",
      if reused:
        " (" & dir & " kept as it is)"
      else:
        " (clone removed)"
    return
  c.lock["items"][key] =
    %*{"dir": "$deps/" & name, "url": url, "commit": commit, "version": ""}
  c.setPathLines(c.pathLines & ("--path:\"" & modPath & "\""))
  c.writeCfg
  c.lock["nimcfg"] = %c.wholeCfg
  c.saveLock
  if missing.len > 0:
    echo "deps: next, add each missing requirement with its git URL (a bare name is in ",
      "https://github.com/nim-lang/packages packages.json): ", missing.join(", ")

proc main() =
  var
    args: seq[string]
    root = currentSourcePath().parentDir.parentDir
    gitRef, dirArg, pathArg: string
    dry = false
  for kind, k, v in getopt():
    case kind
    of cmdArgument:
      args.add k
    of cmdLongOption, cmdShortOption:
      case k
      of "root":
        root = v
      of "ref":
        gitRef = v
      of "dir":
        dirArg = v
      of "path":
        pathArg = v
      of "dry":
        dry = true
      else:
        fail "unknown option --" & k
    of cmdEnd:
      discard
  if args.len == 0:
    fail "usage: deps status|sync|check|regen|add <git-url> [--ref:R] [--dir:D] [--path:P] [--dry] [--root:DIR]"
  var c = Ctx(root: absolutePath(root).normalizedPath, mounts: readMounts())
  c.lock = loadLock(c.root)
  case args[0]
  of "status":
    c.status
  of "sync":
    c.sync
  of "check":
    if not c.check:
      quit 1
  of "regen":
    c.regen
  of "add":
    if args.len < 2:
      fail "add needs a git URL"
    c.add(args[1], gitRef, dirArg, pathArg, dry)
  else:
    fail "unknown command " & args[0]

main()
