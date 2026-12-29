## Guard test for tools/deps.nim: the nimble file's `requires` and atlas.lock must agree,
## on throwaway projects: direct and transitive requirements locked, every entry required, URLs
## matched with their owner (forge aliases too), commit pins kept, features followed only when
## selected, comments and blank lines inside lists handled, the recorded nimble file present;
## deps.unused excusing a locked package's requirement, never the project's own, and failing
## when stale; `check` naming a checkout that is not at its locked commit, one whose `.git` is a
## file too, and saying who moves it: Atlas, or for a symbolic link its owner.
## A line of nim.cfg outside the Atlas section must be in the lock's copy too: `atlas rep` puts
## that copy in nim.cfg's place, and CI lost `--path:"src"` when the lock held the section alone.
## `regen` never writes a damaged nim.cfg into the lock: without an end mark it refuses, a missing
## or empty file comes back from the lock's copy, and `regen` names each line that leaves the lock;
## a lock's copy without a section does not grow with each `regen`. (Seen to fail without the
## restore of an empty file and without the named lines.) Misplaced marks, in either file, stop
## `check` and `regen`; seen to fail when only the first section is looked at.
## Another package's longer path is no path of this one. (Seen to fail with any path that holds
## the name counting.)
## A dangling link and a commit git cannot say are named as that. (Seen to fail with each naming
## removed, with git left to look above a damaged checkout, and with a `.git` that is a file not
## taken for a checkout.)
## `check` names a stale nimble copy and advises `regen` only when the marks are sound; seen to
## fail with that advice always given.
## A line that is a mark but for a blank is the project's own; seen to fail with marks trimmed.
## Places in the lock's copy are "entry N"; seen to fail with "line N" for both files.
## The path regressions fail if a bare tilde ends a target, `~=` stays attached to a target,
## or backslashes stop delimiting names.
## `check` and `regen` are the only commands. `sync`, `status`, `add` and `add --dry` exit 1 with
## the usage and leave the project's folder byte for byte as it was. (Seen to fail while the tool
## had those commands: `sync` cloned and `status` exited 0; with an unknown command run as
## `check`; and with the usage left out after an unknown option.)
## Under AddressSanitizer, returning a slice of the stripped target leaked the original
## string in the locked transitive requirement case.
## Without `run`'s leak assertion, a leak on a path where the tool is expected to fail
## passed, its exit code taken for the refusal.
## Seen failing: at the unlocked transitive requirement with a `check` that compares only the
## lock, nim.cfg, deps/ and the nimble copy; and with single rules of `check` removed;
## with no note for a checkout beside its lock;
## and, with commit signing set in the user's git settings, without `commit.gpgsign=false`.

import std/[algorithm, json, os, osproc, sequtils, strutils]

type Dep = tuple[key, url, nimble: string]
  ## nimble: the package's own nimble text ("" = none)

proc main() =
  let fx = getTempDir() / "parseSSVIB-tdeps-" & $getCurrentProcessId()
  removeDir(fx)
  createDir(fx)
  let tool = fx / "deps".addFileExt(ExeExt)
  let src = currentSourcePath().parentDir.parentDir / "tools" / "deps.nim"
  # Built as the tester builds the tests (its --flags), in a cache of its own.
  let (cout, ccode) = execCmdEx(
    quoteShell(getCurrentCompilerExe()) & " c --hints:off --warnings:off " &
      getEnv("NIM_TEST_FLAGS") & " --nimcache:" & quoteShell(fx / "cache") & " -o:" &
      quoteShell(tool) & " " & quoteShell(src)
  )
  doAssert ccode == 0, cout
  const
    beginMark = "############# begin Atlas config section ##########"
    endMark = "############# end Atlas config section   ##########"
    emptySection = @[beginMark, "--noNimblePath", endMark, ""]
    restored = "deps: nim.cfg was missing or empty: it comes back from the lock's copy"
  var n = 0

  proc snapshot(dir: string): seq[(string, string)] =
    ## Every file, folder and link under `dir`, a file with what it holds.
    for path in walkDirRec(
      dir, yieldFilter = {pcFile, pcDir, pcLinkToFile, pcLinkToDir}, relative = true
    ):
      result.add (
        path,
        if fileExists(dir / path):
          readFile(dir / path)
        else:
          "",
      )
    result.sort

  proc run(args: string): (string, int) =
    result = execCmdEx(quoteShell(tool) & " " & args)
    # LeakSanitizer can exit with the same code as an expected command failure.
    doAssert "LeakSanitizer: detected memory leaks" notin result[0], result[0]

  # A project whose nim.cfg, paths and nimble copy agree with its lock, so only `requires`
  # can make check fail. Returns check's output and exit code.
  proc check(
      nimble: string,
      deps: seq[Dep],
      keepNimble = true,
      nimbleName = "proj.nimble",
      commit = "0".repeat(40),
      unused = "",
  ): (string, int) =
    inc n
    let root = fx / ("p" & $n)
    var cfg = @["############# begin Atlas config section ##########", "--noNimblePath"]
    let items = newJObject()
    for d in deps:
      createDir(root / "deps" / d.key)
      if d.nimble.len > 0:
        writeFile(root / "deps" / d.key / d.key & ".nimble", d.nimble)
      items[d.key] =
        %*{"dir": "$deps/" & d.key, "url": d.url, "commit": commit, "version": ""}
      cfg.add "--path:\"deps/" & d.key & "\""
    cfg.add ["############# end Atlas config section   ##########", ""]
    createDir(root)
    let lock = %*{
      "items": items,
      "nimcfg": cfg,
      "nimbleFile": {"filename": "proj.nimble", "content": nimble.split('\n')},
    }
    writeFile(root / "atlas.lock", lock.pretty)
    writeFile(root / "nim.cfg", cfg.join("\n"))
    if keepNimble:
      writeFile(root / nimbleName, nimble)
    if unused.len > 0:
      writeFile(root / "deps.unused", unused)
    run("check --root:" & quoteShell(root))

  const winim = "https://github.com/khchen/winim"
  let child: Dep = ("child", "https://github.com/a/child", "")
  try:
    var (o, c) = check(
      "requires \"nim >= 2.0\"\nrequires \"" & winim & " >= 3.9\"\n",
      @[("winim", winim, "requires \"child\"\n"), child],
    )
    doAssert c == 0, "a locked transitive requirement:\n" & o

    block wholeCfg:
      let root = fx / ("p" & $n)
      let section = readFile(root / "nim.cfg")
      let whole = "# ours\n--path:\"src\"\n\n" & section & "\n--define:after\n"
      writeFile(root / "nim.cfg", whole)
      (o, c) = run("check --root:" & quoteShell(root))
      doAssert c == 1 and "outside the Atlas section" in o,
        "lines the lock does not have:\n" & o
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0 and readFile(root / "nim.cfg") == whole,
        "regen changed the project's own lines:\n" & o
      doAssert restored notin o.splitLines,
        "regen reported a restore for an existing file:\n" & o
      var locked: seq[string]
      for line in parseFile(root / "atlas.lock")["nimcfg"]:
        locked.add line.getStr
      doAssert locked.join("\n") == whole, "the lock's copy: " & $locked
      (o, c) = run("check --root:" & quoteShell(root))
      doAssert c == 0, "check after regen:\n" & o

      # nim.cfg gone: the lock's copy comes back, the project's own lines with it.
      # So it does for one that holds nothing.
      let lockText = readFile(root / "atlas.lock")
      for text in ["gone", "", " \n\n", "\xEF\xBB\xBF"]:
        if text == "gone":
          removeFile(root / "nim.cfg")
        else:
          writeFile(root / "nim.cfg", text)
        (o, c) = run("regen --root:" & quoteShell(root))
        doAssert c == 0 and readFile(root / "nim.cfg") == whole and
          o.splitLines.count(restored) == 1,
          "nim.cfg was not restored from " & text.escape & ":\n" & o
        doAssert readFile(root / "atlas.lock") == lockText, "regen changed the lock"

      # A line taken out of nim.cfg leaves the lock too, and regen names it.
      writeFile(root / "nim.cfg", whole.replace("--path:\"src\"\n", ""))
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0 and o.count("it leaves the lock's copy too") == 1 and
        "too: --path:\"src\"" in o, "a line left the lock without a word:\n" & o
      writeFile(root / "nim.cfg", whole)
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0 and "leaves" notin o, "regen named a line that stays:\n" & o

      # No end mark: what is the project's own cannot be told; nothing is written.
      let cut =
        whole.replace("############# end Atlas config section   ##########\n", "")
      writeFile(root / "nim.cfg", cut)
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 1 and "has Atlas marks at line 4." in o,
        "regen took a damaged nim.cfg:\n" & o
      doAssert readFile(root / "nim.cfg") == cut and
        readFile(root / "atlas.lock") == lockText, "a refused regen wrote something"
      writeFile(root / "nim.cfg", whole)

      discard check("", @[])
      let emptyRoot = fx / ("p" & $n)
      let emptyLock = parseFile(emptyRoot / "atlas.lock")
      emptyLock["nimcfg"] = newJArray()
      writeFile(emptyRoot / "atlas.lock", emptyLock.pretty)
      removeFile(emptyRoot / "nim.cfg")
      (o, c) = run("check --root:" & quoteShell(emptyRoot))
      doAssert c == 1 and "Atlas section differs" in o,
        "check accepted a missing nim.cfg with an empty lock copy:\n" & o

      let project = @[" " & beginMark, endMark & " ", ""]
      for copy in [emptySection, project]:
        emptyLock["nimcfg"] = %copy
        writeFile(emptyRoot / "atlas.lock", emptyLock.pretty)
        removeFile(emptyRoot / "nim.cfg")
        (o, c) = run("regen --root:" & quoteShell(emptyRoot))
        let expected =
          if copy == project:
            project.join("\n")
          else:
            ""
        doAssert c == 0 and
          readFile(emptyRoot / "nim.cfg") == expected & emptySection.join("\n"),
          "regen failed to restore " & $copy & ":\n" & o

      # The lock's copy without a section, as Atlas pins a nim.cfg that has none.
      for copy in [newSeq[string](), @["# ours", "--path:\"src\"", ""]]:
        let bare = parseFile(root / "atlas.lock")
        bare["nimcfg"] = %copy
        writeFile(root / "atlas.lock", bare.pretty(2))
        writeFile(root / "nim.cfg", copy.join("\n"))
        (o, c) = run("regen --root:" & quoteShell(root))
        let once = readFile(root / "nim.cfg")
        doAssert c == 0 and once.count("--path:\"src\"") == min(copy.len, 1), once
        (o, c) = run("regen --root:" & quoteShell(root))
        doAssert c == 0 and readFile(root / "nim.cfg") == once,
          "nim.cfg grew with a second regen:\n" & readFile(root / "nim.cfg")
        (o, c) = run("check --root:" & quoteShell(root))
        doAssert "nim.cfg" notin o, "check after regen without a section:\n" & o

    (o, c) =
      check("requires \"winim\"\n", @[("winim", winim, "requires \"child >= 1\"\n")])
    doAssert c == 1 and "winim" in o and "child" in o,
      "an unlocked transitive requirement:\n" & o

    (o, c) = check("requires \"winim\", \"missing\"\n", @[("winim", winim, "")])
    doAssert c == 1 and "missing" in o, "an unlocked direct requirement:\n" & o

    (o, c) = check("requires \"winim\"\n", @[("winim", winim, ""), child])
    doAssert c == 1 and "child" in o, "an entry nothing requires:\n" & o

    (o, c) = check(
      "requires \"https://github.com/other-owner/winim\"\n", @[("winim", winim, "")]
    )
    doAssert c == 1 and "other-owner" in o,
      "another owner's URL matched the lock:\n" & o

    (o, c) =
      check("requires \"git@github.com:KHCHEN/winim.git\"\n", @[("winim", winim, "")])
    doAssert c == 0, "the ssh form of the locked URL:\n" & o

    (o, c) = check(
      "requires \"winim\"\nfeature \"extras\":\n  requires \"child\"\n\n" &
        "task t, \"\":\n  discard\n",
      @[("winim", winim, "feature \"x\":\n  requires \"y\"\n")],
    )
    doAssert c == 0, "an unselected feature's requirement counted:\n" & o

    (o, c) =
      check("requires \"winim\" # previously \"oldpkg\"\n", @[("winim", winim, "")])
    doAssert c == 0, "a comment read as a requirement:\n" & o

    (o, c) = check("requires \"winim#head\"\n", @[("winim", winim, "")])
    doAssert c == 0, "a # inside the string:\n" & o

    (o, c) = check("requires \"winim\"\n", @[("winim", winim, "")], keepNimble = false)
    doAssert c == 1 and "proj.nimble" in o and "no such file" in o,
      "a missing nimble file the lock records:\n" & o

    (o, c) = check(
      "requires \"winim\"\n", @[("winim", winim, "")], nimbleName = "other.nimble"
    )
    doAssert c == 1 and "proj.nimble" in o,
      "another nimble file stood in for the recorded one:\n" & o

    let extras = "feature \"extras\":\n  requires \"child\"\n"
    (o, c) = check("requires \"winim >= 3.9 [extras]\"\n", @[("winim", winim, extras)])
    doAssert c == 1 and "child" in o,
      "a selected feature's requirement was skipped:\n" & o
    (o, c) =
      check("requires \"winim >= 3.9 [extras]\"\n", @[("winim", winim, extras), child])
    doAssert c == 0, "a selected feature's locked requirement:\n" & o

    (o, c) = check(
      "requires \"winim\",\n  # a note\n\n  \"missing\"\n", @[("winim", winim, "")]
    )
    doAssert c == 1 and "missing" in o, "a comment line ended a requires list:\n" & o
    (o, c) = check(
      "requires(\n  \"winim\", # a note\n  \"missing\"\n)\n", @[("winim", winim, "")]
    )
    doAssert c == 1 and "missing" in o, "a parenthesised list:\n" & o
    (o, c) = check(
      "#[\nrequires \"obsolete\"\n]#\nrequires \"winim\"\n", @[("winim", winim, "")]
    )
    doAssert c == 0, "a requirement inside a block comment counted:\n" & o

    (o, c) = check("requires \"gh:other-owner/winim\"\n", @[("winim", winim, "")])
    doAssert c == 1 and "other-owner" in o, "a forge alias lost its owner:\n" & o
    (o, c) = check("requires \"gh:khchen/winim >= 3.9\"\n", @[("winim", winim, "")])
    doAssert c == 0, "the forge alias of the locked URL:\n" & o

    (o, c) = check(
      "requires \"winim\", \"https://github.com/other-owner/nim\"\n",
      @[("winim", winim, "")],
    )
    doAssert c == 1 and "other-owner/nim" in o,
      "a repository called nim passed as the compiler:\n" & o

    (o, c) =
      check("requires \"winim#" & "1".repeat(40) & "\"\n", @[("winim", winim, "")])
    doAssert c == 1 and "1".repeat(40) in o,
      "a commit pin other than the locked one:\n" & o
    (o, c) = check(
      "requires \"winim#" & "a".repeat(40) & "\"\n",
      @[("winim", winim, "")],
      commit = "A".repeat(40),
    )
    doAssert c == 0, "a commit pin of the locked commit:\n" & o

    # deps.unused: a locked package's requirement the project never builds.
    let gui = "requires \"child\", \"glfw\", \"https://github.com/x/vulkan\"\n"
    (o, c) = check(
      "requires \"winim\"\n",
      @[("winim", winim, gui), child],
      unused =
        "# backends\nwinim glfw   # SDL only\nwinim https://github.com/x/vulkan.git\n",
    )
    doAssert c == 0 and "2 requirement(s)" in o,
      "deps.unused excuses a locked package's requirements:\n" & o
    (o, c) = check(
      "requires \"winim\"\n", @[("winim", winim, gui), child], unused = "winim glfw\n"
    )
    doAssert c == 1 and "vulkan" in o and "deps.unused" in o,
      "only the listed requirement is excused:\n" & o
    (o, c) = check(
      "requires \"winim\", \"glfw\"\n", @[("winim", winim, "")], unused = "proj glfw\n"
    )
    doAssert c == 1 and "proj.nimble requires" in o,
      "the project's own requirement is never excused:\n" & o
    (o, c) =
      check("requires \"winim\"\n", @[("winim", winim, "")], unused = "winim glfw\n")
    doAssert c == 1 and "line 1" in o, "a stale deps.unused line:\n" & o
    (o, c) = check(
      "requires \"winim\"\n",
      @[("winim", winim, "requires \"child\"\n"), child],
      unused = "winim child\n",
    )
    doAssert c == 1 and "in the lock after all" in o,
      "a listed requirement that is locked:\n" & o
    (o, c) = check("requires \"winim\"\n", @[("winim", winim, "")], unused = "winim\n")
    doAssert c == 1 and "want" in o, "a malformed deps.unused line:\n" & o

    # A repository to clone and to link: a package a/foo that requires b/foo.
    let repo = fx / "RUNNER~1" / "foo"
    createDir(repo)
    writeFile(repo / "foo.nimble", "requires \"https://github.com/b/foo\"\n")
    let git =
      "git -c user.name=t -c user.email=t@t -c init.defaultBranch=main " &
      "-c commit.gpgsign=false -C " & quoteShell(repo)
    for cmd in [" init -q", " add -A", " commit -q -m x"]:
      let (gout, gcode) = execCmdEx(git & cmd)
      doAssert gcode == 0, gout
    let url = repo.replace('\\', '/')

    block sectionDefine:
      # The project's own line before the section, a define and a blank line inside it.
      discard check("", @[])
      let root = fx / ("p" & $n)
      let own = "--path:\"src\"\n"
      let define = "--define:\"feature.foo.x\""
      writeFile(
        root / "nim.cfg",
        own & readFile(root / "nim.cfg").replace(endMark, define & "\n\n" & endMark),
      )
      let given = parseFile(root / "atlas.lock")
      given["nimcfg"] = %readFile(root / "nim.cfg").split("\n")
      writeFile(root / "atlas.lock", given.pretty(2))
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0, o

    block atlasMarks:
      const
        own = "--path:\"src\""
        fileMarks = "nim.cfg has Atlas marks at "
        lockMarks = "atlas.lock's nimcfg has Atlas marks at "
        rule =
          "Expected no Atlas marks or exactly one begin mark followed by one end mark."
        stale = "the lock's nimbleFile.content is stale"
      discard check("", @[])
      let staleRoot = fx / ("p" & $n)
      writeFile(staleRoot / "proj.nimble", "# edited\n")
      (o, c) = run("check --root:" & quoteShell(staleRoot))
      doAssert c == 1 and (stale & " (fix: deps regen)") in o.splitLines,
        "check missed the stale nimble copy or its repair advice:\n" & o
      for (cfg, locked, fault) in [
        (@[beginMark, own], emptySection, fileMarks & "line 1"),
        (@[endMark, own, beginMark], emptySection, fileMarks & "line 1, line 3"),
        (
          @[endMark, own] & emptySection,
          emptySection,
          fileMarks & "line 1, line 3, line 5",
        ),
        (
          @[beginMark, own] & emptySection,
          emptySection,
          fileMarks & "line 1, line 3, line 5",
        ),
        (
          emptySection & @[beginMark],
          emptySection,
          fileMarks & "line 1, line 3, line 5",
        ),
        (@[own, endMark], emptySection, fileMarks & "line 2"),
        (
          emptySection & emptySection,
          emptySection,
          fileMarks & "line 1, line 3, line 5, line 7",
        ),
        (emptySection, @[own, beginMark], lockMarks & "entry 2"),
        (emptySection, @[own, endMark, own, beginMark], lockMarks & "entry 2, entry 4"),
        (
          emptySection,
          @[beginMark] & emptySection,
          lockMarks & "entry 1, entry 2, entry 4",
        ),
      ]:
        discard check("", @[])
        let root = fx / ("p" & $n)
        let lock = parseFile(root / "atlas.lock")
        lock["nimcfg"] = %locked
        let lockText = lock.pretty
        let cfgText = cfg.join("\n")
        writeFile(root / "atlas.lock", lockText)
        writeFile(root / "nim.cfg", cfgText)
        writeFile(root / "proj.nimble", "# edited\n")
        for cmd in ["check", "regen"]:
          (o, c) = run(cmd & " --root:" & quoteShell(root))
          doAssert c == 1 and (fault & ". " & rule) in o,
            cmd & " missed " & fault & ":\n" & o
          if cmd == "check":
            doAssert stale in o.splitLines,
              "check missed the stale nimble copy without repair advice:\n" & o
          doAssert "fix: deps regen" notin o, "check suggested a refused regen:\n" & o
          doAssert readFile(root / "nim.cfg") == cfgText and
            readFile(root / "atlas.lock") == lockText, cmd & " changed a file"

      discard check("", @[])
      let root = fx / ("p" & $n)
      let lock = parseFile(root / "atlas.lock")
      lock["nimcfg"] = %*[own, beginMark]
      writeFile(root / "atlas.lock", lock.pretty)
      writeFile(root / "nim.cfg", endMark)
      (o, c) = run("check --root:" & quoteShell(root))
      doAssert c == 1 and (fileMarks & "line 1") in o and (lockMarks & "entry 2") in o,
        "check missed one of two faults:\n" & o
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 1 and (lockMarks & "entry 2") in o,
        "regen missed the lock fault:\n" & o
      removeFile(root / "nim.cfg")
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 1 and not fileExists(root / "nim.cfg"),
        "restored a damaged copy:\n" & o

    # deps/foobar's line is not deps/foo's.
    discard check("", @[("foo", "https://github.com/a/foo", "")])
    let near = fx / ("p" & $n)
    createDir(near / "deps" / "foobar")
    for file in ["atlas.lock", "nim.cfg"]:
      let text = readFile(near / file)
      writeFile(
        near / file,
        text.replace("path:\"deps/foo", "path:\"deps/foobar").replace(
          "path:\\\"deps/foo", "path:\\\"deps/foobar"
        ),
      )
    (o, c) = run("check --root:" & quoteShell(near))
    doAssert c == 1 and "entry foo (deps/foo) has no --path line" in o,
      "deps/foobar stood in for deps/foo:\n" & o

    # A checkout beside the lock: check names it and passes, and says who moves it.
    let (head, headCode) = execCmdEx(git & " rev-parse HEAD")
    doAssert headCode == 0, head
    let (second, secondCode) = execCmdEx(git & " commit -q --allow-empty -m y")
    doAssert secondCode == 0, second
    proc gitAt(dir, args: string): string =
      let (output, code) = execCmdEx("git " & args, workingDir = dir)
      doAssert code == 0, output
      result = output.strip

    for linked in [false, true]:
      when defined(windows):
        if linked:
          continue # a link needs a right that a user there does not have
      discard check("requires \"foo\"\n", @[("foo", url, "")], commit = head.strip)
      let
        atRoot = fx / ("p" & $n)
        rootArg = " --root:" & quoteShell(atRoot)
        dep = atRoot / "deps" / "foo"
      removeDir(dep)
      if linked:
        createSymlink(repo, dep)
      else:
        discard gitAt(atRoot, "clone -q " & quoteShell(repo) & " " & quoteShell(dep))
      # a/foo requires b/foo, which this lock does not have: only the note is looked at here.
      (o, c) = run("check" & rootArg)
      doAssert "note: deps/foo is at " in o and head[0 ..< 10] in o,
        "check did not name a checkout beside its lock:\n" & o
      if linked:
        doAssert "(a link: move it yourself)" in o,
          "check sent a link's owner to Atlas:\n" & o
        # The link leads nowhere: named as that.
        removeFile(dep)
        createSymlink(fx / "nowhere", dep)
        (o, c) = run("check" & rootArg)
        doAssert c == 1 and "remove the link deps/foo" in o, "a dangling link:\n" & o
      else:
        doAssert "(atlas rep atlas.lock)" in o, "check did not say who moves it:\n" & o
        discard gitAt(dep, "checkout -q --detach " & head.strip)
        (o, c) = run("check" & rootArg)
        doAssert "note: " notin o, "check named a checkout at its locked commit:\n" & o

        # Without explicit checkout scope, Git discovers the project beyond the damaged HEAD.
        let gitCommit =
          "-c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm "
        let lockPath = atRoot / "atlas.lock"
        let kept = atRoot / "keep"
        discard gitAt(atRoot, "-c init.defaultBranch=main init -q")
        writeFile(atRoot / ".git" / "info" / "exclude", "/*\n!/keep\n")
        writeFile(kept, "first\n")
        discard gitAt(atRoot, "add keep")
        discard gitAt(atRoot, gitCommit & "first")
        let first = gitAt(atRoot, "rev-parse HEAD")
        writeFile(kept, "second\n")
        discard gitAt(atRoot, gitCommit & "second -a")
        let second = gitAt(atRoot, "rev-parse HEAD")
        let locked = readFile(lockPath).replace(head.strip, first)
        writeFile(lockPath, locked)
        writeFile(dep / ".git" / "HEAD", "nonsense\n")
        (o, c) = run("check" & rootArg)
        doAssert "git cannot say its commit: fatal" in o,
          "check missed the damaged checkout (exit " & $c & "):\n" & o
        doAssert gitAt(atRoot, "rev-parse HEAD") == second and
          gitAt(atRoot, "branch --show-current") == "main" and
          readFile(kept) == "second\n",
          "check moved the project's HEAD, branch or files"
        doAssert readFile(lockPath) == locked, "check changed the lock"

    block gitFile:
      # Like a worktree, this checkout points to its metadata with a .git file.
      discard check("requires \"foo\"\n", @[("foo", url, "")], commit = head.strip)
      let root = fx / ("p" & $n)
      let dep = root / "deps" / "foo"
      removeDir(dep)
      discard gitAt(
        root,
        "clone -q --separate-git-dir " & quoteShell(root / "foo.git") & " " &
          quoteShell(repo) & " " & quoteShell(dep),
      )
      doAssert fileExists(dep / ".git")
      (o, c) = run("check --root:" & quoteShell(root))
      doAssert "git cannot say its commit" notin o and
        "note: deps/foo is at " & gitAt(repo, "rev-parse HEAD")[0 ..< 10] in o,
        "check could not read a checkout whose .git is a file:\n" & o

    block notOurs:
      # Fetching, moving, adding and listing are Atlas's. The library is not there, so a
      # command that fetched would show in the folder.
      discard check("requires \"bar\"\n", @[("bar", url, "")], commit = head.strip)
      let root = fx / ("p" & $n)
      removeDir(root / "deps" / "bar")
      let before = snapshot(root)
      for cmd in [
        "sync", "status", "add " & quoteShell(url), "add " & quoteShell(url) & " --dry"
      ]:
        (o, c) = run(cmd & " --root:" & quoteShell(root))
        doAssert c == 1 and "usage: deps check|regen" in o,
          cmd & " is no command of the tool:\n" & o
        doAssert snapshot(root) == before, cmd & " changed the project's folder"

    # A requirement written as a URL, an alias or a path, with each form of version, names
    # the locked package.
    let foo: Dep = ("foo", "https://github.com/a/foo", "")
    for target in [
      "https://github.com/a/foo", "gh:a/foo", "/home/a/foo", r"\Users\a\foo",
      r"\Users\RUNNER~1\foo", "\\Users\\a\\foo\\",
    ]:
      for suffix in ["", "~= 1.2", " ~= 1.2", ">= 1.0", " >= 1.0", "#head", " #head"]:
        let req = target & suffix
        (o, c) = check("requires \"" & req.replace("\\", "\\\\") & "\"\n", @[foo])
        doAssert c == 0, "check did not find the locked package for " & req & ":\n" & o
    (o, c) =
      check("requires \"foo\", \"\\\\Users\\\\a\\\\foo~\"\n", @[foo, ("foo~", "", "")])
    doAssert c == 0, "check did not keep the trailing tilde:\n" & o
  finally:
    removeDir(fx)

main()
