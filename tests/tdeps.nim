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
## The markers test saw `regen` rewrite a nim.cfg whose end mark stood before its begin mark
## (the `inside` guard of cfgSection removed), and `check` fail after `regen` kept a stray end
## mark above the section.

import std/[json, os, osproc, strutils]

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
      doAssert readFile(root / "atlas.lock") == lockText, "regen changed the lock"

      let cut =
        whole.replace("############# end Atlas config section   ##########\n", "")
      writeFile(root / "nim.cfg", cut)
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 1 and "no end mark" in o, "regen accepted a damaged nim.cfg:\n" & o
      doAssert readFile(root / "nim.cfg") == cut and
        readFile(root / "atlas.lock") == lockText, "a refused regen wrote something"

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

    block markersOutOfOrder:
      const
        beginMark = "############# begin Atlas config section ##########"
        endMark = "############# end Atlas config section   ##########"
      (o, c) = check("", @[])
      doAssert c == 0, "an empty dependency fixture:\n" & o
      let root = fx / ("p" & $n)
      let lockText = readFile(root / "atlas.lock")

      # The end mark is above the begin mark: it does not close the section.
      let swapped =
        [endMark, "--noNimblePath", beginMark, "--path:\"src\"", ""].join("\n")
      writeFile(root / "nim.cfg", swapped)
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 1 and "no end mark" in o, "regen accepted swapped marks:\n" & o
      doAssert readFile(root / "nim.cfg") == swapped and
        readFile(root / "atlas.lock") == lockText, "a refused regen wrote something"

      # A stray end mark above a complete section is a project line, kept by regen.
      let stray = [endMark, "--path:\"src\"", beginMark, "--noNimblePath", endMark, ""]
      writeFile(root / "nim.cfg", stray.join("\n"))
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0 and readFile(root / "nim.cfg") == stray.join("\n"),
        "regen changed a stray end mark or the project's lines:\n" & o
      (o, c) = run("check --root:" & quoteShell(root))
      doAssert c == 0, "check after regen with a stray end mark:\n" & o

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
    (o, c) = run("add " & quoteShell(repo) & " --dry --root:" & quoteShell(addRoot))
    doAssert " -> deps/foo," in o, "add cut the path at RUNNER~1:\n" & o
    doAssert c == 0 and "NOT IN THE LOCK" in o,
      "add counted b/foo as the package itself:\n" & o

    for gone in [false, true]:
      discard check("", @[])
      let root = fx / ("p" & $n)
      let own = "--path:\"src\"\n"
      writeFile(root / "nim.cfg", own & readFile(root / "nim.cfg"))
      (o, c) = run("regen --root:" & quoteShell(root))
      doAssert c == 0, o
      if gone:
        removeFile(root / "nim.cfg")
      (o, c) = run("add " & quoteShell(repo) & " --root:" & quoteShell(root))
      doAssert c == 0, "add:\n" & o
      let cfg = readFile(root / "nim.cfg")
      doAssert cfg.startsWith(own) and "--path:\"deps/foo\"" in cfg,
        "add did not keep project lines, nim.cfg gone = " & $gone & ":\n" & cfg
      var locked: seq[string] = @[]
      for line in parseFile(root / "atlas.lock")["nimcfg"]:
        locked.add line.getStr
      doAssert locked.join("\n") == cfg, "add saved a different config in the lock"

    discard check("", @[])
    let damagedRoot = fx / ("p" & $n)
    let damagedLock = readFile(damagedRoot / "atlas.lock")
    let damagedCfg =
      readFile(damagedRoot / "nim.cfg").replace(
        "############# end Atlas config section   ##########\n", ""
      ) & "--path:\"src\"\n"
    writeFile(damagedRoot / "nim.cfg", damagedCfg)
    (o, c) = run("add " & quoteShell(repo) & " --root:" & quoteShell(damagedRoot))
    doAssert c == 1 and "no end mark" in o, "add accepted a damaged nim.cfg:\n" & o
    doAssert readFile(damagedRoot / "nim.cfg") == damagedCfg and
      readFile(damagedRoot / "atlas.lock") == damagedLock,
      "a refused add wrote something"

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
