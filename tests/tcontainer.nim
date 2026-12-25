## Guard test: contrib/devcontainer, the container for people who use this repository, keeps up with
## CI. It fails when the Dockerfile's Nim or nph differs from ci.yml's, when CI installs a system
## package the Dockerfile lacks (a line of ci.yml that ends in `# container: not needed` is left out:
## a job the container does not do), or when a README no longer names what is there. CI's job
## `container` proves that the image builds and that the suite passes in it: the test wants its
## `docker build` and a `docker exec` that runs `nim test`.
##
## Seen to fail: with contrib/devcontainer renamed; with another Nim in the Dockerfile, in ci.yml
## or left out of the folder's README; with another nph; with a package installed in ci.yml only;
## with the link gone from README.md; with the `docker build` step gone from ci.yml; with the
## `docker exec` line that runs `nim test` gone from it.

import std/[os, strutils]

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

proc main() =
  let root = currentSourcePath().parentDir.parentDir
  let folder = root / "contrib" / "devcontainer"
  let dockerfile = page(folder / "Dockerfile")
  let ci = page(root / ".github" / "workflows" / "ci.yml")

  var nim, nph = ""
  for line in dockerfile.splitLines:
    if line.startsWith("ARG NIM_VERSION="):
      nim = line.split('=')[1].strip
    elif line.startsWith("ARG NPH_VERSION="):
      nph = line.split('=')[1].strip
  doAssert nim.len > 0, "the Dockerfile has no ARG NIM_VERSION"
  doAssert nph.len > 0, "the Dockerfile has no ARG NPH_VERSION"
  doAssert "nph/releases/download/v" & nph & "/" in ci,
    "ci.yml does not use nph " & nph & ", the Dockerfile does"
  var seen = 0
  for line in ci.splitLines:
    let at = line.find("nim-version:")
    if at >= 0:
      let value = line[at + "nim-version:".len .. ^1].split('#')[0]
      let version = value.strip(chars = {' ', '\'', '"', '}'})
      doAssert version == nim, "ci.yml uses Nim " & version & ", the Dockerfile " & nim
      inc seen
  doAssert seen > 0, "ci.yml names no nim-version"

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
    tested = tested or "docker exec" in command and "nim test" in command
  doAssert built, "no job of ci.yml runs `docker build` on contrib/devcontainer"
  doAssert tested, "no job of ci.yml runs `nim test` through `docker exec`"

main()
