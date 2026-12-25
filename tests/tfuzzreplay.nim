## The libFuzzer target (tests/fuzz/fuzzparse.nim) is built as its standalone replayer and
## run on its synthetic inputs, so it cannot stop compiling or start failing unnoticed. It
## gets the tester's --flags (NIM_TEST_FLAGS).
##
## Seen to fail with a type error inside `testOneInput`, and with an unknown option in
## NIM_TEST_FLAGS.

import std/[os, osproc]

proc main() =
  # its own folder: getTempDir() is shared when this file is run without the tester
  let work = getTempDir() / "ssvib-fuzzreplay-" & $getCurrentProcessId()
  createDir(work)
  var args = @["c", "-r", "--hints:off", "--warnings:off"]
  args.add parseCmdLine(getEnv("NIM_TEST_FLAGS"))
  args.add [
    "-d:fuzzStandalone",
    "--panics:on",
    "--nimcache:" & work / "nimcache",
    "-o:" & work / "fuzzparse".addFileExt(ExeExt),
    currentSourcePath().parentDir / "fuzz" / "fuzzparse.nim",
  ]
  let p =
    startProcess(getCurrentCompilerExe(), args = args, options = {poParentStreams})
  let code = p.waitForExit
  p.close
  removeDir(work)
  doAssert code == 0, "tests/fuzz/fuzzparse.nim: the replay failed (exit " & $code & ")"

main()
