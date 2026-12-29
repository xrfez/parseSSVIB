## Guard test for tools/deps.nim check: the nimble file's `requires` and atlas.lock must agree,
## on throwaway projects: direct and transitive requirements locked, every entry required, URLs
## matched with their owner (forge aliases too), commit pins kept, features followed only when
## selected, comments and blank lines inside lists handled, the recorded nimble file present;
## and `deps add`'s report on a package's own requirements; deps.unused excusing a locked
## package's requirement, never the project's own, and failing when stale; `check` naming a
## checkout that is not at its locked commit, and `sync` leaving a symbolic link alone.
## A line of nim.cfg outside the Atlas section must be in the lock's copy too: `atlas rep` puts
## that copy in nim.cfg's place, and CI lost `--path:"src"` when the lock held the section alone.
## Before the config checks, `regen` and `add` lost project lines when nim.cfg was missing
## and accepted a section without an end mark. Treating the whole lock copy as the Atlas
## section when it had no begin mark left empty configs bare and duplicated project lines.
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
## The whole-config test saw `check` succeed with a section-only lock. It also failed when
## extraction read past the Atlas section or required markers, when the full read required
## nim.cfg to exist, and when `regen` saved only the section.
## Checking only the first section let stray or duplicate marks through and missed a
## damaged lock copy. Moving validation after the clone left deps/foo on a refused add.
## Skipping validation in `check` hid bad marks behind advice to run `regen`.
## Trimming marks rejected ordinary project lines. Checking marks on `add --dry`
## refused a preview that should leave both files alone.
## Rebuilding the Atlas section from paths alone lost its feature define on a real add.
## With the restore notice removed, regen and a failed add silently restored nim.cfg.
## Always suggesting regen made check recommend it for damaged marks and a stale nimble copy.
## Using line labels for both copies reported JSON array positions as lockfile lines.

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
    restored = "deps: restored nim.cfg from the lock's copy"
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
    var cfg = @[beginMark, "--noNimblePath"]
    let items = newJObject()
    for d in deps:
      createDir(root / "deps" / d.key)
      if d.nimble.len > 0:
        writeFile(root / "deps" / d.key / d.key & ".nimble", d.nimble)
      items[d.key] =
        %*{"dir": "$deps/" & d.key, "url": d.url, "commit": commit, "version": ""}
      cfg.add "--path:\"deps/" & d.key & "\""
    cfg.add [endMark, ""]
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

      let lockText = readFile(root / "atlas.lock")
      removeFile(root / "nim.cfg")
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0 and readFile(root / "nim.cfg") == whole,
        "regen did not restore a missing nim.cfg:\n" & o
      doAssert o.splitLines.count(restored) == 1,
        "regen missed the restore notice:\n" & o
      doAssert readFile(root / "atlas.lock") == lockText, "regen changed the lock"

      (o, c) = check("", @[])
      doAssert c == 0, "an empty dependency fixture:\n" & o
      let emptyRoot = fx / ("p" & $n)
      let emptyLock = parseFile(emptyRoot / "atlas.lock")
      emptyLock["nimcfg"] = newJArray()
      writeFile(emptyRoot / "atlas.lock", emptyLock.pretty)
      removeFile(emptyRoot / "nim.cfg")
      (o, c) = run("check --root:" & quoteShell(emptyRoot))
      doAssert c == 1 and "Atlas section differs" in o,
        "check accepted a missing nim.cfg with an empty lock copy:\n" & o

      let project = @[" " & beginMark, endMark & " ", ""]
      for copy in [emptySection, project, newSeq[string]()]:
        emptyLock["nimcfg"] = %copy
        writeFile(emptyRoot / "atlas.lock", emptyLock.pretty)
        (o, c) = run("regen --root:" & quoteShell(emptyRoot))
        let expected =
          if copy == project:
            project.join("\n")
          else:
            ""
        doAssert c == 0 and
          readFile(emptyRoot / "nim.cfg") == expected & emptySection.join("\n"),
          "regen failed to restore " & $copy & ":\n" & o
        removeFile(emptyRoot / "nim.cfg")

      for copy in [newSeq[string](), @["# ours", "--path:\"src\"", ""]]:
        emptyLock["nimcfg"] = %copy
        writeFile(emptyRoot / "atlas.lock", emptyLock.pretty(2))
        writeFile(emptyRoot / "nim.cfg", copy.join("\n"))
        (o, c) = run("regen --root:" & quoteShell(emptyRoot))
        let once = readFile(emptyRoot / "nim.cfg")
        let lockOnce = readFile(emptyRoot / "atlas.lock")
        doAssert c == 0 and "--noNimblePath" in once,
          "regen did not write an empty Atlas section:\n" & once
        doAssert once.count("--path:\"src\"") == min(copy.len, 1),
          "regen duplicated project lines:\n" & once
        (o, c) = run("regen --root:" & quoteShell(emptyRoot))
        doAssert c == 0 and readFile(emptyRoot / "nim.cfg") == once and
          readFile(emptyRoot / "atlas.lock") == lockOnce,
          "a second regen changed the config or lock:\n" &
            readFile(emptyRoot / "nim.cfg")
        (o, c) = run("check --root:" & quoteShell(emptyRoot))
        doAssert c == 0, "check after regen without a section:\n" & o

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

    # A real add keeps the project's own lines and the Atlas section's feature define.
    for gone in [false, true]:
      discard check("requires \"winim\"\n", @[("winim", winim, "")])
      let root = fx / ("p" & $n)
      let own = "--path:\"src\"\n"
      let define = "--define:\"feature.foo.x\""
      let before =
        own & readFile(root / "nim.cfg").replace(endMark, define & "\n\n" & endMark)
      writeFile(root / "nim.cfg", before)
      let given = parseFile(root / "atlas.lock")
      given["nimcfg"] = %before.split("\n")
      writeFile(root / "atlas.lock", given.pretty(2))
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0, o
      if gone:
        removeFile(root / "nim.cfg")
      (o, c) = run("add " & quoteShell(repo) & " --root:" & quoteShell(root))
      doAssert c == 0, "add:\n" & o
      let cfg = readFile(root / "nim.cfg")
      doAssert cfg.startsWith(own) and "--path:\"deps/foo\"" in cfg,
        "add did not keep project lines, nim.cfg gone = " & $gone & ":\n" & cfg
      doAssert cfg.count(define) == 1, "add lost the section's define:\n" & cfg
      doAssert cfg.splitLines ==
        @[
          own.strip, beginMark, "--noNimblePath", "--path:\"deps/foo\"",
          "--path:\"deps/winim\"", define, endMark, "",
        ], "add duplicated Atlas section lines or kept blank entries:\n" & cfg
      var locked: seq[string] = @[]
      for line in parseFile(root / "atlas.lock")["nimcfg"]:
        locked.add line.getStr
      doAssert locked.join("\n") == cfg, "add saved a different config in the lock"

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
