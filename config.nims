# Build configuration and tasks of parseSSVIB.
import std/[hashes, os, strutils]

switch("outdir", "bin")
switch("path", thisDir() / "src")
  # the package itself, also where nim.cfg has no path line

proc namesAfter(task: string): string =
  ## Everything after the word `task` on the command line: test names and options for the tester.
  var seen = false
  for i in 1 .. paramCount():
    if seen:
      result.add " " & quoteShell(paramStr(i))
    elif cmpIgnoreStyle(paramStr(i), task) == 0:
      # as nim finds a task: `testrelease` too
      seen = true

proc testerHash(): string =
  ## Of everything that the program of tests/tester.nim is made of. It keeps the paths of its
  ## checkout and of its compiler: in a copied checkout it would run the tests of the original.
  let tests = getCurrentDir() / "tests"
  var source = [NimVersion, hostOS, hostCPU, selfExe(), tests].join("\n")
  for file in [
    "config.nims",
    "nim.cfg",
    "tests" / "config.nims",
    "tests" / "nim.cfg",
    "tests" / "tester.nim",
    "tests" / "tester.nims",
  ]:
    if fileExists(file):
      source.add readFile(file)
  result = toHex(hash(source))

proc newFolder(prefix: string): string =
  ## A folder `prefix<n>` that this call alone has made: `mkdir` fails for one that is there.
  const mkdir = when defined(windows): "cmd /c mkdir " else: "mkdir "
  for i in 0 .. 999:
    result = prefix & $i
    if gorgeEx(mkdir & quoteShell(result)).exitCode == 0:
      return
  quit "cannot make a folder " & prefix & "<n>: clear bin/"

proc builtTester(): string =
  ## The program of tests/tester.nim, built when it is not there. Two `nim test` at once must not
  ## replace it under each other, nor under a run that uses it, so it is never written twice: its
  ## name holds a hash of what it is made of, and it is built in a folder of this build's own.
  ## A changed tester gets a new name; the old programs stay in bin/ until somebody clears it, and
  ## so does the folder of a build that was killed.
  if not fileExists("tests" / "tester.nim"): # called in a folder within the checkout
    quit "no tests/tester.nim here: run this in the checkout's own folder"
  # Whole paths: `gorgeEx` works in the folder of this file, `selfExec` in the current one. They
  # differ in a checkout inside another, where nim runs the task of the outer config.nims.
  let bin = getCurrentDir() / "bin"
  mkDir bin
  while true:
    let source = testerHash()
    result = bin / ("tester-task-" & source).addFileExt(ExeExt)
    if fileExists(result):
      return
    let own = newFolder(bin / "tester-build-")
    let built = own / "tester".addFileExt(ExeExt)
    var error = ""
    try:
      selfExec "c --hints:off --warnings:off --nimcache:" & quoteShell(own / "cache") &
        " -o:" & quoteShell(built) & " tests/tester.nim"
      # A source that changed meanwhile: nobody knows which one this is, so it is built again.
      if testerHash() == source:
        # `ln` fails when another build was first. Without links (Windows, some mounts) the
        # program is moved, when no other is there.
        let linked =
          not defined(windows) and
          gorgeEx("ln " & quoteShell(built) & " " & quoteShell(result)).exitCode == 0
        if not linked and not fileExists(result):
          mvFile(built, result)
    except OSError as e:
      error = e.msg
    rmDir own
    if error.len > 0 and not fileExists(result):
      quit error # the compiler has said what is wrong

proc waitUntilFree(exe: string) =
  ## Linux starts no program that somebody still has open for writing: "Text file busy", 126 from
  ## the shell. Seen once, on a CI machine, right after a build; who held it is not known. Asked
  ## before the run, so that no test runs twice; after about ten seconds the run says it itself.
  when not defined(windows):
    # The shell waits: nim runs `gorgeEx` of a constant command, a `sleep`, only once.
    discard gorgeEx(
      "i=0; while [ $i -lt 50 ]; do " & exe & " --check-args >/dev/null 2>&1; " &
        "[ $? -eq 126 ] || exit 0; sleep 0.2; i=$((i+1)); done"
    )

proc runTests(args: string) =
  ## Builds and runs tests/tester.nim with `args`. Exits as the tester does: 1 when a file
  ## failed, 2 when the arguments are wrong.
  let exe = quoteShell(builtTester())
  waitUntilFree exe
  try:
    exec exe & args
  except OSError:
    # `exec` does not tell the exit code, so the tester is asked about the arguments.
    let badArgs = gorgeEx(exe & args & " --check-args").exitCode == 2
    quit(if badArgs: 2 else: 1)

task test, "Run the tests: every tests/t*.nim, in parallel (names narrow it)":
  runTests namesAfter("test")

task testRelease, "Run the tests in -d:release and -d:danger builds (names narrow it)":
  # The task's own --flags come last, here and in `asan`: for the compiler a later flag wins.
  let names = namesAfter("testRelease")
  runTests names & " --flags:-d:release"
  runTests names & " --flags:-d:danger"

task asan, "Run the tests under AddressSanitizer (clang; names narrow it)":
  runTests namesAfter("asan") & " " &
    quoteShell(
      "--flags:--cc:clang -d:useMalloc -d:noSignalHandler --debugger:native " &
        "--passC:-fsanitize=address --passC:-fno-omit-frame-pointer --passL:-fsanitize=address"
    )

task bench,
  "Files per second and MB/s of the decoder on synthetic files (release build)":
  ## `nim c -d:release -r bench/bench.nim <folder>` runs it over your own files.
  selfExec "c -d:release -r --hints:off --warnings:off bench/bench.nim"

task docs, "Generate HTML documentation into htmldocs/":
  selfExec "doc --project --outdir:htmldocs src/parseSSVIB.nim"

task apidoc, "Write docs/api.md from the doc comments":
  selfExec "r --hints:off --warnings:off tools/apidoc.nim"

task fmt, "Format every Nim file with nph (only when no one is editing them)":
  selfExec "r --hints:off --warnings:off tests/tformat.nim --write"

task depsCheck, "Verify atlas.lock, nim.cfg, the nimble requires and deps/ agree":
  selfExec "r --hints:off --warnings:off tools/deps.nim check"
