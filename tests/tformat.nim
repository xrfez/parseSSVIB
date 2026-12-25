## Guard test: every Nim file in src, tests, bench and tools is formatted as `nim fmt` leaves it
## (nph). It only checks and never writes: fix a failure with `nim fmt`.
## Seen to fail: with one unformatted line in a file of bench/.

import std/[os, osproc, strutils]

proc main*() =
  if findExe("nph").len == 0:
    # CI installs nph on Linux only; x86-64 Linux is enough for a check of the text. nph 0.7.0 has
    # no program for arm64.
    doAssert not (defined(linux) and defined(amd64)),
      "nph, the formatter, is not installed: version 0.7.0 from " &
        "https://github.com/arnetheduck/nph/releases"
    echo "nph is not installed: formatting not checked here"
    return
  let root = currentSourcePath().parentDir.parentDir
  var dirs: seq[string]
  for dir in ["src", "tests", "bench", "tools"]:
    if dirExists(root / dir):
      dirs.add dir
  let (output, code) = execCmdEx("nph --check " & dirs.join(" "), workingDir = root)
  doAssert code == 0, "not formatted (run `nim fmt`):\n" & output

when isMainModule:
  main()
