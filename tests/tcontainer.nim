## Guard test: contrib/devcontainer, the container for people who use this repository, keeps up with
## CI. It fails when the Dockerfile's Nim (version, release, addresses, checksums) or nph (version,
## checksum) differs from ci.yml's, when CI installs a system package the Dockerfile lacks (a line
## of ci.yml that ends in `# container: not needed` is left out: a job the container does not do),
## or when a README no longer names what is there. CI's job `container` proves that the image builds
## and that the suite passes in it: the test wants its `docker build` and a `docker exec` that runs
## `tests/tester.nim` with `--once`.
## Held for each checksum of Nim (Linux x64, Linux arm64, Windows x64): both files name it, with the
## same 64 hexadecimal digits, also where only one of them uses it (arm64 the Dockerfile, Windows
## ci.yml). That it is the checksum of the file at either place, only the download itself proves.
## Seen to fail: with contrib/devcontainer renamed; with another Nim version in the Dockerfile, in
## ci.yml or left out of the folder's README; with one character changed in either file in
## NIM_NIGHTLY, any of the three checksums of Nim, any address of Nim, nph's version or nph's
## checksum; with one digit added to a checksum in both files; with a package installed in ci.yml
## only; with the link gone from README.md; with the `docker build` step gone from ci.yml; with the
## `docker exec` line that runs `tests/tester.nim` gone from it; with `--once` gone from that line;
## with the check of a step of ci.yml or of the Dockerfile taken out, the Windows step checking the
## Linux value, and a job that uses setup-nim-action.

import std/[os, sequtils, strutils]

const Checked = " | sha256sum --check --strict - && return 0"
  ## What follows the checksum and the file's name where an archive of Nim is taken as good.

proc page(path: string): string =
  ## The file with LF line ends, whatever the checkout made of them.
  readFile(path).replace("\r\n", "\n")

proc installed(text: string): seq[string] =
  ## The packages of every `apt-get install` and `apt install` in `text`, with options before or
  ## after `install`, continuation lines included and comments left out.
  for line in text.replace("\\\n", " ").splitLines:
    if "# container: not needed" in line:
      continue
    for command in line.multiReplace(("&&", ";"), ("|", ";")).split(';'):
      var manager, install = false
      for word in command.splitWhitespace:
        if word.startsWith("#"):
          break
        elif install and not word.startsWith("-"):
          result.add word
        elif word in ["apt", "apt-get"]:
          manager = true
        elif manager and word == "install":
          install = true

proc setting(text, start: string): string =
  ## What follows `start` on the first line that begins with it, without quotes; else "".
  result = ""
  for line in text.splitLines:
    if line.startsWith(start):
      result = line[start.len .. ^1].strip(chars = {' ', '\'', '"'})
      break

proc addresses(text: string): seq[string] =
  ## The quoted addresses `text` gets an archive of Nim from, in their order.
  result = @[]
  for part in text.split('"'):
    if part.startsWith("https://") and "/nim-${NIM_VERSION}" in part:
      result.add part

proc wrongSize(text: string): seq[string] =
  ## The lines of `text` that set a `NIM_..SHA256..` value which is not 64 hexadecimal digits.
  result = @[]
  for line in text.splitLines:
    let words = line.strip.multiReplace(("ARG ", ""), (": ", "=")).split('=')
    if words[0].startsWith("NIM_") and "SHA256" in words[0] and words.len == 2:
      if words[1].len != 64 or not words[1].allCharsInSet(HexDigits):
        result.add line.strip

proc main() =
  let root = currentSourcePath().parentDir.parentDir
  let folder = root / "contrib" / "devcontainer"
  let dockerfile = page(folder / "Dockerfile")
  let ci = page(root / ".github" / "workflows" / "ci.yml")

  for text in [dockerfile, ci]:
    doAssert text.wrongSize.len == 0, "not a SHA-256: " & text.wrongSize.join(", ")
  for name in [
    "NIM_VERSION", "NIM_NIGHTLY", "NIM_SHA256_LINUX_X64", "NIM_SHA256_LINUX_ARM64",
    "NIM_SHA256_WINDOWS_X64",
  ]:
    let
      here = dockerfile.setting("ARG " & name & "=")
      used = ci.setting("  " & name & ": ")
    doAssert here.len > 0, "the Dockerfile has no ARG " & name
    doAssert used == here, name & ": ci.yml has " & used & ", the Dockerfile " & here
  # Windows takes its archive from the same two places, under a name of its own at each.
  let linux = dockerfile.addresses
  doAssert linux.len == 2, "the Dockerfile does not name two places for Nim"
  let expected =
    linux &
    @[
      linux[0].replace("-${a}.tar.xz", "_x64.zip"),
      linux[1].replace("-${a}.tar.xz", "-windows_x64.zip"),
    ]
  # A further job on Linux may name the same two again.
  doAssert ci.addresses.deduplicate == expected,
    "ci.yml gets Nim from " & $ci.addresses & ", the Dockerfile from " & $linux
  let
    nim = dockerfile.setting("ARG NIM_VERSION=")
    nph = dockerfile.setting("ARG NPH_VERSION=")
  doAssert nph.len > 0, "the Dockerfile has no ARG NPH_VERSION"
  doAssert "nph/releases/download/v" & nph & "/" in ci,
    "ci.yml does not use nph " & nph & ", the Dockerfile does"
  # Every step that gets Nim checks what it got, against the value for its own archive.
  let steps = ci.split("- name: Nim\n")
  doAssert steps.len > 1, "ci.yml has no step `Nim`"
  for part in steps[1 .. ^1]:
    let step = part.split("\n      - ")[0]
    let line =
      if "windows_x64.zip" in step:
        "echo \"$NIM_SHA256_WINDOWS_X64 *$f\"" & Checked
      else:
        "echo \"$NIM_SHA256_LINUX_X64  $f\"" & Checked
    doAssert line in step, "a step `Nim` of ci.yml lacks its check: " & line
  doAssert "echo \"$sum  $f\"" & Checked in dockerfile,
    "the Dockerfile does not check the archive of Nim"
  for line in ci.splitLines:
    if not line.strip.startsWith("#"):
      for other in ["setup-nim-action", "nim-version:"]:
        doAssert other notin line, "ci.yml gets a Nim in another way: " & line.strip
  let nphSum = dockerfile.setting("ARG NPH_SHA256=")
  doAssert nphSum.len == 64 and "\"" & nphSum & "  $RUNNER_TEMP/nph.tar.gz\"" in ci,
    "ci.yml does not check nph against " & nphSum & ", the Dockerfile does"

  let there = dockerfile.installed
  for package in ci.installed:
    doAssert package in there, "CI installs " & package & ", the Dockerfile does not"

  doAssert nim in readFile(folder / "README.md"),
    "contrib/devcontainer/README.md does not name Nim " & nim
  doAssert "contrib/devcontainer/README.md" in page(root / "README.md"),
    "README.md does not link to contrib/devcontainer/README.md"
  var built, tested = false
  for line in ci.splitLines:
    let command = line.split('#')[0]
    built = built or "docker build" in command and "contrib/devcontainer" in command
    tested =
      tested or
      "docker exec" in command and "tests/tester.nim" in command and "--once" in command
  doAssert built, "no job of ci.yml runs `docker build` on contrib/devcontainer"
  doAssert tested,
    "no job of ci.yml runs `tests/tester.nim --once` through `docker exec`"

main()
