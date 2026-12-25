## Guard test: the pages people and coding agents read (README.md and docs/) are true. It fails when
## - a link leads nowhere (a file or a heading), or a page cannot be reached from docs/index.md;
## - README.md grows past `ReadmeLines` or does not lead to docs/index.md;
## - docs/api.md is not what `nim apidoc` writes, or its section `parseSSVIB/toseg` lacks a name that
##   toseg.nim passes on or has one that no caller sees;
## - `nim apidoc` gets the names of a small project made here wrong;
## - an example does not compile and run.
##
## Examples: each `nim` code block of a page is a module of its own, so it must hold every import it
## needs, as a reader copies it. One program imports them all and runs in an empty folder. A block
## that is not a whole example has a second word after `nim`: "```nim fragment".
##
## Seen to fail: with a link to a page and one to a heading that are not there; with a page nobody
## links to; with a doc comment changed after `nim apidoc`; with `VibShotMagic` cut from api.md, and
## `TracePlan` added to it; with an example that does not compile, one that raises and one that calls
## `quit(0)`; and with tools/apidoc.nim no longer following the names toseg.nim passes on, taking
## them from any module beside it, showing what an `except` leaves out, keeping the compiler's
## notes on effects, or leaving the compiler's NaN as it is.

import std/[os, osproc, sets, strutils, tables]
from std/unicode import Rune, `$`, `==`, isAlpha, runes, size, toLower
import ../tools/apidoc

const ReadmeLines = 150

type Place = enum
  text ## an ordinary line
  fence ## the line that opens or closes a code block
  code ## a line of a block that is no whole Nim example
  example ## a line of a whole Nim example

iterator places(page: string): (Place, string) =
  ## Each line of `page` with where it stands. A block opens with three or more backticks or
  ## tildes and closes with at least as many of the same; its first word is the language.
  var open = ""
  var inside = text
  for line in readFile(page).splitLines:
    let bare = line.strip
    var mark = ""
    if bare.startsWith("```") or bare.startsWith("~~~"):
      mark =
        bare[0].repeat(bare.len - bare.strip(trailing = false, chars = {bare[0]}).len)
    let info = bare[mark.len .. ^1].splitWhitespace
    if open.len == 0 and mark.len > 0:
      open = mark
      inside = if info.len == 1 and info[0].toLowerAscii == "nim": example else: code
      yield (fence, line)
    elif open.len > 0 and mark.startsWith(open) and info.len == 0:
      open = ""
      yield (fence, line)
    elif open.len > 0:
      yield (inside, line)
    else:
      yield (text, line)

proc links(page: string): seq[string] =
  ## Where the Markdown links of `page` lead, headings included, code blocks left out.
  for place, line in page.places:
    if place != text:
      continue
    var at = line.find("](")
    while at >= 0:
      let stop = line.find(')', at)
      if stop < 0:
        break
      let target = line[at + 2 ..< stop]
      if target.len > 0 and ":" notin target:
        result.add target
      at = line.find("](", stop)

proc headings(page: string): HashSet[string] =
  ## The names a repository page gives the headings of `page`: small letters, "-" for a space,
  ## other marks left out; the second of the same name ends in "-1".
  var seen: CountTable[string]
  for place, line in page.places:
    let title = line.strip(trailing = false, chars = {'#'})
    if place != text or title.len == line.len or not title.startsWith(" "):
      continue
    var name = ""
    for letter in title.strip.runes:
      if letter == Rune(' '):
        name.add '-'
      elif letter.isAlpha or letter.size > 1 or char(letter) in Digits + {'-', '_'}:
        name.add $letter.toLower
    result.incl(
      if seen[name] == 0:
        name
      else:
        name & "-" & $seen[name]
    )
    seen.inc name

proc examples(page: string): seq[string] =
  ## The page's whole examples, each as it stands there.
  var before = text
  for place, line in page.places:
    if place == example:
      if before != example:
        result.add ""
      result[^1].add line & "\n"
    before = place

proc checkTool() =
  ## What `nim apidoc` makes of names that a module passes on, in a small project made here: `twin` is
  ## in both parts and passed on from one, `inner` is not passed on, and the main module leaves out
  ## `gone`.
  let root = getTempDir() / "parseSSVIB-apidoc-test-" & $getCurrentProcessId()
  createDir(root / "src" / "parseSSVIB")
  defer:
    removeDir(root)
  writeFile(
    root / "src" / "parseSSVIB.nim",
    "import parseSSVIB/whole\nexport whole except gone\n",
  )
  writeFile(
    root / "src" / "parseSSVIB" / "whole.nim",
    "import ./[first, second]\nexport\n  first.twin, kept,\n  Level, gone\n",
  )
  writeFile(
    root / "src" / "parseSSVIB" / "first.nim",
    """
const
  twin* = 1 ## the first twin
  gone* = 2 ## left out
  inner* = 3 ## for the parts only
type Level* = object
  value*: float = NaN
proc kept*() = ## Kept.
  raise newException(ValueError, "no")
""",
  )
  writeFile(
    root / "src" / "parseSSVIB" / "second.nim", "const twin* = 4 ## the second twin\n"
  )
  let api = apiText(root)
  var names: seq[string]
  for line in api.splitLines:
    if line.startsWith("##"):
      names.add line
  doAssert names == @["## parseSSVIB/whole", "### `twin`", "### `Level`", "### `kept`"],
    "nim apidoc shows other names than the export statements: " & $names
  doAssert "the first twin" in api, "nim apidoc shows the twin of the other module"
  doAssert "raises" notin api.toLowerAscii and "{." notin api,
    "nim apidoc shows the compiler's notes on effects:\n" & api
  doAssert "value*: float = NaN" in api, "nim apidoc garbles a default of NaN:\n" & api

proc passedOn(source: string): seq[string] =
  ## The names in the `export` statement of `source`, which runs to the next empty line.
  let first = source.find("\nexport")
  doAssert first >= 0, "toseg.nim has no export statement"
  let after = first + "\nexport".len
  for name in source[after ..< source.find("\n\n", after)].split(','):
    result.add name.strip

proc checkApi(root: string) =
  ## docs/api.md is what `nim apidoc` writes, and its section on toseg has the names toseg.nim passes
  ## on and those it declares, and no other. The second check does not ask the tool what is public.
  let api = readFile(root / "docs" / "api.md")
  let source = readFile(root / "src" / "parseSSVIB" / "toseg.nim")
  let passed = source.passedOn
  var section = ""
  var shown: HashSet[string]
  for line in api.splitLines:
    if line.startsWith("## "):
      section = line["## ".len .. ^1]
    elif line.startsWith("### ") and section == "parseSSVIB/toseg":
      shown.incl line["### ".len .. ^1].strip(chars = {'`'})
  for name in passed:
    doAssert name in shown, "docs/api.md lacks " & name & ", which toseg.nim passes on"
  for name in shown:
    doAssert name in passed or " " & name & "*" in source,
      "docs/api.md has " & name & ", which toseg.nim neither declares nor passes on"
  when not defined(windows): # written on Linux; Windows' wording of it is untried
    doAssert api == apiText(root), "docs/api.md is out of date: run `nim apidoc`"

proc runExamples(root: string, pages: seq[string]) =
  ## Every whole example of `pages` compiles and runs. One program has them all, so that parseSEG is
  ## compiled once and not once a page.
  const Ran = "every example ran"
  # The dependencies, as nim.cfg gives them.
  var paths = @["--path:" & root / "src"]
  for line in lines(root / "nim.cfg"):
    if line.startsWith("--path:"):
      paths.add "--path:" & root / line["--path:".len .. ^1].strip(chars = {'"', ' '})

  let scratch = getTempDir() / "parseSSVIB-pages-" & $getCurrentProcessId()
  createDir(scratch / "run")
  defer:
    removeDir(scratch)
  var program = ""
  for page in pages:
    let shown = page.relativePath(root)
    for k, code in page.examples:
      # An imported module is not the main one: such a block would be skipped, and its faults with it.
      doAssert "isMainModule" notin code,
        shown & ", example " & $(k + 1) &
          ": leave `when isMainModule` out, its body would not be tried"
      # The compiler and a stack trace name the module, and it names the page.
      let name =
        shown.multiReplace(("/", "_"), ("\\", "_"), ("-", "_"), (".", "_")) & "_example" &
        $(k + 1)
      writeFile(scratch / name & ".nim", code)
      program.add "import " & name & "\n"
  program.add "echo \"" & Ran & "\"\n"
  let file = scratch / "examples.nim"
  writeFile(file, program)
  let (output, code) = execCmdEx(
    quoteShellCommand(
      @[getCurrentCompilerExe(), "r", "--hints:off", "--warnings:off"] & paths &
        @["--nimcache:" & scratch / "cache", file]
    ),
    workingDir = scratch / "run",
  )
  doAssert code == 0, "the examples of the pages fail:\n" & output
  # An example that calls `quit` ends the program, and those after it are not tried.
  doAssert output.strip.endsWith(Ran), "an example ends the program early:\n" & output

proc main*() =
  let root = currentSourcePath().parentDir.parentDir
  let index = root / "docs" / "index.md"
  var pages = @[root / "README.md"]
  for page in walkDirRec(root / "docs"):
    if page.endsWith(".md"):
      pages.add page

  for page in pages:
    for link in page.links:
      let parts = link.split('#')
      let target =
        if parts[0].len == 0:
          page
        else:
          page.parentDir / parts[0]
      doAssert fileExists(target) or dirExists(target),
        page.relativePath(root) & " links to " & link & ", which is not there"
      if parts.len == 2 and target.endsWith(".md"):
        doAssert parts[1] in target.headings,
          page.relativePath(root) & " links to " & link & ", a heading that is not there"

  var reached = [index].toHashSet
  var next = @[index]
  while next.len > 0:
    let page = next.pop
    for link in page.links:
      let target = normalizedPath(page.parentDir / link.split('#')[0])
      if target.endsWith(".md") and fileExists(target) and
          not reached.containsOrIncl(target):
        next.add target
  for page in pages[1 .. ^1]:
    doAssert page in reached,
      page.relativePath(root) & " cannot be reached from docs/index.md"

  let readme = readFile(root / "README.md")
  # The line end that closes the last line opens no other.
  doAssert readme.countLines - ord(readme.endsWith('\n')) <= ReadmeLines,
    "README.md has over " & $ReadmeLines & " lines: move detail to docs/"
  doAssert "docs/index.md" in readme, "README.md does not lead to docs/index.md"
  doAssert examples(root / "README.md").len > 0, "README.md has no example"

  checkTool()
  checkApi(root)
  runExamples(root, pages)

when isMainModule:
  main()
