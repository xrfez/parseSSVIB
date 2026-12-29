## Guard test for tools/deps.nim check: the nimble file's `requires` and atlas.lock must agree,
## on throwaway projects: direct and transitive requirements locked, every entry required, URLs
## matched with their owner (forge aliases too), commit pins kept, features followed only when
## selected, comments and blank lines inside lists handled, the recorded nimble file present;
## and `deps add`'s report on a package's own requirements; deps.unused excusing a locked
## package's requirement, never the project's own, and failing when stale; `check` naming a
## checkout that is not at its locked commit, and `sync` leaving a symbolic link alone.
## A line of nim.cfg outside the Atlas section must be in the lock's copy too: `atlas rep` puts
## that copy in nim.cfg's place, and CI lost `--path:"src"` when the lock held the section alone.
## `regen` never writes a damaged nim.cfg into the lock: without an end mark it refuses, a missing
## or empty file comes back from the lock's copy, and `regen` names each line that leaves the lock;
## a lock's copy without a section does not grow with each
## `regen`; a real `add` keeps the project's own lines, and a define inside the section. (Seen to
## fail without the restore of an empty file and without the named lines.) Misplaced marks, in either file, stop `check`, `regen` and
## `add`; seen to fail when only the first section is looked at, and with the look after the clone.
## `add --dry` moves no commit and removes no folder; `add` refuses the place of another locked
## package; another package's longer path is no path of this one. (Seen to fail with a dry run that
## works in deps/NAME, without the refusal, and with any path that holds the name counting.)
## Dangling links, a deps/ that is a link and a commit git cannot say are named as that. (Seen to
## fail with each naming removed, and with git left to look above a damaged checkout.)
## A failed `add` still says that the restore happened. `check` names a stale nimble copy and
## advises `regen` only when the marks are sound; seen to fail with that advice always given.
## A line that is a mark but for a blank is the project's own; seen to fail with marks trimmed.
## `add --dry` previews with damaged marks; seen to fail when it checks them. A real `add` leaves
## exactly one section, without blank entries. Places in the lock's copy are "entry N"; seen to
## fail with "line N" for both files.
## The path regressions fail if a bare tilde ends a target, `~=` stays attached to a target,
## or backslashes stop delimiting names.
## Under AddressSanitizer, returning a slice of the stripped target leaked the original
## string in the locked transitive requirement case.
## Without `run`'s leak assertion, a leak on a path where the tool is expected to fail
## passed, its exit code taken for the refusal.
## Seen failing: at the unlocked transitive requirement with a `check` that compares only the
## lock, nim.cfg, deps/ and the nimble copy; and with single rules of `check` removed;
## with no note for a checkout beside its lock; with `sync` checking out through a symbolic link;
## and, with commit signing set in the user's git settings, without `commit.gpgsign=false`.

import std/[json, os, osproc, sequtils, strutils]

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

    # add: a package a/foo that requires b/foo is not "in the lock" because of its own name.
    let repo = fx / "RUNNER~1" / "foo"
    createDir(repo)
    writeFile(repo / "foo.nimble", "requires \"https://github.com/b/foo\"\n")
    let git =
      "git -c user.name=t -c user.email=t@t -c init.defaultBranch=main " &
      "-c commit.gpgsign=false -C " & quoteShell(repo)
    for cmd in [" init -q", " add -A", " commit -q -m x"]:
      let (gout, gcode) = execCmdEx(git & cmd)
      doAssert gcode == 0, gout
    discard check("", @[])
    let addRoot = fx / ("p" & $n)
    let beforeDry = readFile(addRoot / "atlas.lock")
    writeFile(addRoot / "nim.cfg", endMark)
    (o, c) = run("add " & quoteShell(repo) & " --dry --root:" & quoteShell(addRoot))
    doAssert c == 0, "add --dry refused damaged marks:\n" & o
    doAssert readFile(addRoot / "nim.cfg") == endMark and
      readFile(addRoot / "atlas.lock") == beforeDry, "add --dry changed a file"
    doAssert " -> deps/foo," in o, "add cut the path at RUNNER~1:\n" & o
    doAssert "NOT IN THE LOCK" in o, "add counted b/foo as the package itself:\n" & o

    # A real add, with nim.cfg there and gone: the project's own lines stay in both files.
    for gone in [false, true]:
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
      if gone:
        removeFile(root / "nim.cfg")
      (o, c) = run("add " & quoteShell(repo) & " --root:" & quoteShell(root))
      doAssert c == 0, "add:\n" & o
      let cfg = readFile(root / "nim.cfg")
      doAssert cfg.startsWith(own) and "--path:\"deps/foo\"" in cfg,
        "add, nim.cfg gone = " & $gone & ":\n" & cfg
      doAssert cfg.count(define) == 1, "add lost the section's define:\n" & cfg
      doAssert cfg.splitLines ==
        @[
          own.strip, beginMark, "--noNimblePath", "--path:\"deps/foo\"", define,
          endMark, "",
        ], "add duplicated Atlas section lines or kept blank entries:\n" & cfg
      var locked: seq[string]
      for line in parseFile(root / "atlas.lock")["nimcfg"]:
        locked.add line.getStr
      doAssert locked.join("\n") == cfg, "the lock's copy after add: " & $locked

    block failedAddAfterRestore:
      discard check("", @[])
      let root = fx / ("p" & $n)
      let cfgPath = root / "nim.cfg"
      let original = readFile(cfgPath)
      removeFile(cfgPath)
      (o, c) = run(
        "add " & quoteShell(repo) & " --ref:missing-test-ref --root:" & quoteShell(root)
      )
      doAssert c == 1 and "nothing was changed" in o and readFile(cfgPath) == original,
        "add did not restore nim.cfg before the checkout failed:\n" & o
      let lines = o.splitLines
      doAssert lines[0] == restored and lines.count(restored) == 1,
        "failed add missed the restore notice:\n" & o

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
        for cmd in ["check", "regen", "add " & quoteShell(repo)]:
          (o, c) = run(cmd & " --root:" & quoteShell(root))
          doAssert c == 1 and (fault & ". " & rule) in o,
            cmd & " missed " & fault & ":\n" & o
          if cmd == "check":
            doAssert stale in o.splitLines,
              "check missed the stale nimble copy without repair advice:\n" & o
          doAssert "fix: deps regen" notin o, "check suggested a refused regen:\n" & o
          doAssert readFile(root / "nim.cfg") == cfgText and
            readFile(root / "atlas.lock") == lockText, cmd & " changed a file"
          doAssert not dirExists(root / "deps" / "foo"), "a refused add left deps/foo"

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

    block dryAndPlaces:
      let (first, _) = execCmdEx(git & " rev-parse HEAD")
      let (ahead, aheadCode) = execCmdEx(git & " commit -q --allow-empty -m ahead")
      doAssert aheadCode == 0, ahead
      let (last, _) = execCmdEx(git & " rev-parse HEAD")
      discard check("", @[])
      let root = fx / ("p" & $n)
      let place = root / "deps" / "foo"
      let add = "add " & quoteShell(repo) & " --root:" & quoteShell(root)
      # A dry run leaves an empty deps/foo, and one with a clone at its commit.
      createDir(place)
      (o, c) = run(add & " --dry")
      doAssert c == 0 and dirExists(place), "a dry run removed an empty folder:\n" & o
      let (made, madeCode) =
        execCmdEx("git clone -q " & quoteShell(repo) & " " & quoteShell(place))
      doAssert madeCode == 0, made
      (o, c) = run(add & " --dry --ref:" & first.strip)
      doAssert c == 0 and first[0 ..< 10] in o, "a dry run with --ref:\n" & o
      proc head(): string =
        execCmdEx("git -C " & quoteShell(place) & " rev-parse HEAD").output

      doAssert head() == last, "a dry run moved deps/foo"
      doAssert toSeq(walkDir(root / "deps")).len == 1, "a dry run left its clone"
      (o, c) = run(add & " --ref:" & first.strip)
      doAssert c == 0 and head() == first, "add did not take the clone to --ref:\n" & o
      # The place of a locked package whose checkout is not there.
      for dir in ["foo", "other"]:
        discard check("", @[("bar", "https://github.com/a/bar", "")])
        let root = fx / ("p" & $n)
        let lockFile = root / "atlas.lock"
        writeFile(lockFile, readFile(lockFile).replace("deps/bar", "deps/foo"))
        removeDir(root / "deps")
        let before = readFile(lockFile)
        (o, c) = run(
          "add " & quoteShell(repo) & " --dry --dir:" & dir & " --root:" &
            quoteShell(root)
        )
        doAssert (c == 1 and "is the place of bar" in o) == (dir == "foo"), o
        doAssert readFile(lockFile) == before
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

    # A checkout beside the lock: check names it and passes; sync moves it, but never a link's.
    let (head, headCode) = execCmdEx(git & " rev-parse HEAD")
    doAssert headCode == 0, head
    let (second, secondCode) = execCmdEx(git & " commit -q --allow-empty -m y")
    doAssert secondCode == 0, second
    for linked in [false, true]:
      when defined(windows):
        if linked:
          continue # a link needs a right that a user there does not have
      discard check(
        "requires \"foo\"\n",
        @[("foo", repo.replace('\\', '/'), "")],
        commit = head.strip,
      )
      let
        atRoot = fx / ("p" & $n)
        dep = atRoot / "deps" / "foo"
      removeDir(dep)
      if linked:
        createSymlink(repo, dep)
      else:
        let (cloned, cloneCode) =
          execCmdEx("git clone -q " & quoteShell(repo) & " " & quoteShell(dep))
        doAssert cloneCode == 0, cloned
      # a/foo requires b/foo, which this lock does not have: only the note is looked at here.
      (o, c) = run("check --root:" & quoteShell(atRoot))
      doAssert "note: deps/foo is at " in o and head[0 ..< 10] in o,
        "check did not name a checkout beside its lock:\n" & o
      (o, c) = run("sync --root:" & quoteShell(atRoot))
      doAssert c == 0, o
      let (now, nowCode) = execCmdEx("git -C " & quoteShell(dep) & " rev-parse HEAD")
      doAssert nowCode == 0 and (now == head) != linked,
        "sync, with a link = " & $linked & ":\n" & o
      (o, c) = run("check --root:" & quoteShell(atRoot))
      doAssert ("note: " in o) == linked, "check after sync:\n" & o
      proc gitAt(dir, args: string): string =
        let (output, code) = execCmdEx("git " & args, workingDir = dir)
        doAssert code == 0, output
        result = output.strip

      if linked:
        doAssert "move it yourself" in o, "check sent a link's owner to sync:\n" & o
        # Removing the marker makes a linked checkout at its locked commit look ordinary.
        proc linkedStatus(commit: string): tuple[output: string, code: int] =
          let path = atRoot / "atlas.lock"
          let before = readFile(path)
          writeFile(path, before.replace(head.strip, commit))
          result = run("status --root:" & quoteShell(atRoot))
          writeFile(path, before)

        (o, c) = linkedStatus(now.strip)
        doAssert c == 0 and "[LINK: sync leaves it]" in o,
          "status missed the link at its locked commit:\n" & o
        # The link leads nowhere: named as that, by check and by sync.
        removeFile(dep)
        createSymlink(fx / "nowhere", dep)
        (o, c) = run("check --root:" & quoteShell(atRoot))
        doAssert c == 1 and "remove the link deps/foo" in o, "a dangling link:\n" & o
        (o, c) = run("sync --root:" & quoteShell(atRoot))
        doAssert c == 1 and "leads nowhere" in o, "sync passed a dangling link:\n" & o
        removeFile(dep)
        # deps/ itself a link to another tree's: refused, and that tree stays as it is.
        let other = fx / "othertree"
        createDir(other)
        discard execCmdEx(
          "git clone -q " & quoteShell(repo) & " " & quoteShell(other / "foo")
        )
        removeDir(atRoot / "deps")
        createSymlink(other, atRoot / "deps")
        (o, c) = run("sync --root:" & quoteShell(atRoot))
        doAssert c == 1 and "deps/ is a symbolic link" in o, "sync through deps/:\n" & o
        let (kept, keptCode) =
          execCmdEx("git -C " & quoteShell(other / "foo") & " branch --show-current")
        doAssert keptCode == 0 and kept.strip == "main",
          "another tree's checkout was moved: " & kept
        (o, c) = linkedStatus(gitAt(other / "foo", "rev-parse HEAD"))
        doAssert c == 0 and "[LINK: sync leaves it]" in o,
          "status missed the deps/ link at its locked commit:\n" & o
        (o, c) = linkedStatus(head.strip)
        doAssert c == 0 and "MISMATCH (a link: move it yourself)" in o,
          "status sent the owner of the deps/ link to sync:\n" & o

        # Removing either link guard lets add detach the temporary linked clone at the tag.
        discard check("", @[])
        let linkRoot = fx / ("p" & $n)
        let linkDeps = linkRoot / "deps"
        let linkLock = linkRoot / "atlas.lock"
        let linkCfg = linkRoot / "nim.cfg"
        let originalLock = readFile(linkLock)
        let originalCfg = readFile(linkCfg)
        let checkout = other / "foo"
        let tip = gitAt(checkout, "rev-parse HEAD")
        discard gitAt(checkout, "tag add-link-target " & head.strip)
        removeDir(linkDeps)
        createSymlink(other, linkDeps)
        let args = "add " & quoteShell(repo.replace('\\', '/'))
        let rootArg = " --root:" & quoteShell(linkRoot)
        var failures: seq[string] = @[]
        (o, c) = run(args & " --dir:absent" & rootArg)
        if c != 1 or "deps/ is a symbolic link" notin o or dirExists(other / "absent"):
          failures.add "add did not refuse the deps/ link before cloning:\n" & o
          writeFile(linkLock, originalLock)
          writeFile(linkCfg, originalCfg)
        for parentLink in [true, false]:
          if not parentLink:
            removeFile(linkDeps)
            createDir(linkDeps)
            createSymlink(checkout, linkDeps / "foo")
          let link = if parentLink: "deps/" else: "deps/foo"
          let kind = if parentLink: "deps/" else: "checkout"
          for flags in [
            " --dry", " --dry --ref:add-link-target", "", " --ref:add-link-target"
          ]:
            (o, c) = run(args & flags & rootArg)
            if "--dry" in flags:
              if c != 0:
                failures.add "add --dry refused the " & kind & " link:\n" & o
            elif c != 1 or link & " is a symbolic link" notin o:
              failures.add "add did not refuse the " & kind & " link (exit " & $c &
                "):\n" & o
            if gitAt(checkout, "rev-parse HEAD") != tip or
                gitAt(checkout, "branch --show-current") != "main":
              failures.add "add moved the " & kind & " link's target"
              discard gitAt(checkout, "checkout -q main")
            if readFile(linkLock) != originalLock or readFile(linkCfg) != originalCfg:
              failures.add "add rewrote the lock or nim.cfg through the " & kind &
                " link"
              writeFile(linkLock, originalLock)
              writeFile(linkCfg, originalCfg)
        doAssert failures.len == 0, failures.join("\n")
      else:
        # Without explicit checkout scope, Git discovers the project beyond the damaged HEAD.
        let url = repo.replace('\\', '/')
        let gitCommit =
          "-c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm "
        let rootArg = " --root:" & quoteShell(atRoot)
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
        discard gitAt(atRoot, "config remote.origin.url " & quoteShell(url))

        let locked = readFile(lockPath).replace(head.strip, first)
        let unlocked =
          locked.replace("\"foo\":", "\"other\":").replace("deps/foo", "deps/other")
        doAssert unlocked != locked
        writeFile(dep / ".git" / "HEAD", "nonsense\n")
        var failures: seq[string] = @[]
        for command in ["check", "status", "sync", "add", "add --ref"]:
          let adding = command.startsWith("add")
          let lockContent = if adding: unlocked else: locked
          writeFile(lockPath, lockContent)
          let args =
            if adding:
              "add " & quoteShell(url) &
                (if command == "add": "" else: " --ref:" & first)
            else:
              command
          let (output, code) = run(args & rootArg)
          let diagnosed =
            if command in ["check", "status"]:
              "git cannot say its commit: fatal" in output
            else:
              code == 1 and "failed:\nfatal:" in output
          if not diagnosed:
            failures.add command & " missed the damaged checkout (exit " & $code & "):\n" &
              output
          if gitAt(atRoot, "rev-parse HEAD") != second or
              gitAt(atRoot, "branch --show-current") != "main" or
              readFile(kept) != "second\n":
            failures.add command & " moved the project's HEAD, branch or files"
            discard gitAt(atRoot, "checkout -q main")
          if readFile(lockPath) != lockContent:
            failures.add command & " changed the lock"
        doAssert failures.len == 0, failures.join("\n")

        discard check("", @[])
        let addRoot = fx / ("p" & $n)
        let addDep = addRoot / "deps" / "foo"
        let addLockPath = addRoot / "atlas.lock"
        let emptyLock = readFile(addLockPath)
        let addRootArg = " --root:" & quoteShell(addRoot)
        let tip = gitAt(repo, "rev-parse HEAD")
        for reused in [false, true]:
          for pinned in [false, true]:
            if dirExists(addDep):
              removeDir(addDep)
            writeFile(addLockPath, emptyLock)
            if reused:
              # Like a worktree, this checkout points to its metadata with a .git file.
              let gitDir = addRoot / ("foo.git-" & $pinned)
              discard gitAt(
                addRoot,
                "clone -q --separate-git-dir " & quoteShell(gitDir) & " " &
                  quoteShell(repo) & " " & quoteShell(addDep),
              )
              doAssert fileExists(addDep / ".git")
            let args =
              "add " & quoteShell(url) & (if pinned: " --ref:" & head.strip
              else: "")
            (o, c) = run(args & " --dry" & addRootArg)
            doAssert c == 0 and readFile(addLockPath) == emptyLock, o
            if reused:
              doAssert gitAt(addDep, "rev-parse HEAD") == tip,
                "add --dry moved the reused clone"
            else:
              doAssert not dirExists(addDep), "add --dry left a new checkout"
            (o, c) = run(args & addRootArg)
            doAssert c == 0, o
            let expected = if pinned: head.strip else: tip
            doAssert gitAt(addDep, "rev-parse HEAD") == expected,
              "add used the wrong commit"
            (o, c) = run("status" & addRootArg)
            doAssert c == 0 and " head " & expected[0 ..< 10] in o, o
            doAssert "[LINK:" notin o,
              "status marked an ordinary checkout as a link:\n" & o
            (o, c) = run("check" & addRootArg)
            doAssert "git cannot say its commit" notin o, o
            (o, c) = run("sync" & addRootArg)
            doAssert c == 0 and "ok    foo" in o, o

    discard check("", @[("foo", "https://github.com/a/foo", ""), ("foo~", "", "")])
    let root = fx / ("p" & $n)
    createDir(root / "deps" / "occupied")
    writeFile(root / "deps" / "occupied" / "keep", "")
    for target in [
      "https://github.com/a/foo", "gh:a/foo", "/home/a/foo", r"C:\Users\a\foo",
      r"C:\Users\RUNNER~1\foo", "C:\\Users\\a\\foo\\",
    ]:
      for suffix in ["", "~= 1.2", " ~= 1.2", ">= 1.0", " >= 1.0", "#head", " #head"]:
        let req = target & suffix
        (o, c) = run(
          "add " & quoteShell(req) & " --dry --dir:occupied --root:" & quoteShell(root)
        )
        doAssert c != 0 and "foo is already in the lock" in o,
          "add did not find the locked package for " & req & ":\n" & o
    (o, c) = run(
      "add " & quoteShell(r"C:\Users\a\foo~") & " --dry --dir:occupied --root:" &
        quoteShell(root)
    )
    doAssert c != 0 and "foo~ is already in the lock" in o,
      "add did not keep the trailing tilde:\n" & o
  finally:
    removeDir(fx)

main()
