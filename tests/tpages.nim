## Guard test: the pages people and coding agents read (README.md and docs/) are true. It fails when
## - a link leads nowhere (a file or a heading), or a page cannot be reached from docs/index.md;
## - README.md grows past `ReadmeLines` or does not lead to docs/index.md;
## - docs/api.md is not what `nim apidoc` writes, or its section `parseSSVIB/toseg` lacks a name that
##   toseg.nim passes on or has one that no caller sees;
## - docs/api.md names a `docs/...md` file in its text that is not there;
## - `nim apidoc` gets the names of a small project made here wrong;
## - an example does not compile and run, raises an error (also one it catches itself), shows
##   nothing of what it prints, or prints other lines than the page shows.
##
## On Windows one check is skipped: that docs/api.md equals what the tool writes there. The page is
## written on Linux, and whether the compiler on Windows words it the same is untried.
##
## Examples: each `nim` code block of a page is a module of its own, so it must hold every import it
## needs, as a reader copies it. A block that is not a whole example has a second word after `nim`:
## "```nim fragment". One program imports all plain ```nim blocks. It takes two files made
## with tests/vibsynth.nim, `0001.VIB` (6601 frames) and `0002.VIB` (3601 frames, a later start),
## and with PARSESEG_VENDOR_PATH set to the repository's vendormaps/. Before each example the folder
## of those files is made anew, with fresh copies, and becomes the current one. The program gets the
## two names without a folder, as a reader types them, so a page can show a path its example prints.
##
## A "```text" block is what the example before it prints: its lines must come out, together and in
## that order; decimals beyond the sixth are not compared, the last digits of a fit may differ
## between machines. Every whole example has such a block, or nothing says that it did its work.
## Most pages show the lines of the first file, so the program also prints every error raised
## (`globalRaiseHook`), and there must be none: that holds for both files and for an example that
## catches the error. A plain `ValueError` is not printed: reading a vendor map raises and catches
## it many times over.
##
## Seen to fail: with a link to a page and one to a heading that are not there; with a page nobody
## links to; with a doc comment changed after `nim apidoc`; with `VibShotMagic` cut from api.md, and
## `TracePlan` added to it; with an example that no "```text" block follows, and one with an empty
## block; with an example that does not compile, one that raises and one that calls `quit(0)`; and
## with tools/apidoc.nim no longer following the names toseg.nim passes on, taking them from any
## module beside it, showing what an `except` leaves out, keeping the compiler's notes on effects,
## or leaving the compiler's NaN as it is. In README.md's example, `doAssert shot.len < 0` inside
## the loop fails it, as does a misspelled vendor map field in the guide's read-back example.
## Given the two files by their full paths, README.md's example fails: it prints the path it wrote.
## With `docs/limits.md` renamed in the doc comment of `toseg`'s `writeSegy` and `nim apidoc` run,
## `checkPaths` fails, and with the page's name back in, it passes.
## The "```nim program" in many-files.md runs separately on folders. Its three "```console"
## blocks show the mixed, repeat and successful runs. The old example refused both units,
## mistook 2026 for a controller serial, accepted files and lost the parent of a linked folder.
## Seen to fail with `of pcDir: discard`, the existing-file check removed, or `quit(0)`.
## Also with the argument, extension, empty tree or link checks removed, a path printed twice,
## a read error left uncaught or the input path used without `expandFilename`. A failed move
## prints an extra line with the full OSError message or the Windows line ending left on it.
## Each folder link survives its check if its own deferred cleanup is removed.
## The format page fails with valveCal at offset 5, vvCycle2 set to 3 bytes, or vcReference
## typed as uint16. Removing the index link leaves the format page unreachable.
## In its Python reader, min in place of max prints -15000.0 counts, and removing the signature
## check lets an input marked as the other kind through.

import std/[enumutils, os, osproc, sequtils, sets, strutils, tables]
from std/unicode import Rune, `$`, `==`, isAlpha, runes, size, toLower
import ../tools/apidoc
import parseSSVIB/[decode, types]
import ./vibsynth

when defined(windows):
  from std/winlean import removeDirectoryW

const ReadmeLines = 150

type Place = enum
  text ## an ordinary line
  fence ## the line that opens or closes a code block
  shown ## a line of a "```text" block: what an example prints
  code ## a line of a block that is no whole Nim example
  example ## a line of a whole Nim example
  program ## a standalone Nim program
  console ## what the standalone program prints
  python ## a standalone Python program

iterator places(page: string): (Place, string) =
  ## Each line of `page` with where it stands. A block opens with three or more backticks or
  ## tildes and closes with at least as many of the same.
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
      inside =
        case info.join(" ").toLowerAscii
        of "nim": example
        of "nim program": program
        of "console": console
        of "text": shown
        of "python": python
        else: code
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

type Example = object
  code: string
  shown: seq[string] ## the output blocks that follow it

proc examples(page: string, source = example, output = shown): seq[Example] =
  ## The page's whole examples, each as it stands there.
  var before = text
  for place, line in page.places:
    if place == source:
      if before != source:
        result.add Example()
      result[^1].code.add line & "\n"
    elif place == output and result.len > 0:
      if before != output:
        result[^1].shown.add ""
      result[^1].shown[^1].add line & "\n"
    before = place

type ByteField = object
  offset, size: int
  kind: string

proc byteLayout(page, heading: string): Table[string, ByteField] =
  var inside = false
  var nextOffset = 0
  for place, line in page.places:
    if place == text and line.startsWith("## "):
      inside = line == heading
    elif inside and place == text and line.startsWith("| "):
      let cells = line.split('|')
      let offsetCell = cells[1].strip
      if offsetCell.len > 0 and offsetCell.allCharsInSet(Digits):
        let name = cells[4].strip.strip(chars = {'`'})
        let offset = offsetCell.parseInt
        let size = cells[2].strip.parseInt
        doAssert offset == nextOffset,
          name & " offset " & $offset & " leaves a gap or overlap at " & $nextOffset
        doAssert name notin result, "duplicate byte layout field " & name
        result[name] = ByteField(
          offset: offset, size: size, kind: cells[3].strip.strip(chars = {'`'})
        )
        nextOffset += size

proc checkField[T](
    layout: Table[string, ByteField], name: string, data: openArray[byte], expected: T
) =
  let field = layout[name]
  when T is string:
    let kind = "ascii"
    let size = expected.len
  else:
    let kind = $T
    let size = sizeof(T)
  doAssert field.size == size, name & " size " & $field.size & " should be " & $size
  doAssert field.kind == kind, name & " type " & field.kind & " should be " & kind
  doAssert field.offset + field.size <= data.len, name & " falls outside its record"
  when T is string:
    for i, c in expected:
      doAssert data[field.offset + i] == byte(c), name & " bytes differ from parseVib"
  else:
    var bits = 0'u32
    for i in 0 ..< field.size:
      bits = bits or (uint32(data[field.offset + i]) shl (8 * i))
    doAssert cast[T](bits) == expected,
      name & " at offset " & $field.offset & " differs from parseVib"

proc checkByteLayout(page: string) =
  let header = byteLayout(page, "## Header")
  let frame = byteLayout(page, "## Frame")
  doAssert header.len == 17 and frame.len == 11,
    "byte layout has an unexpected number of fields"

  var synth = SynthVib(
    start: VibTime(year: 2019, month: 12, day: 31, hour: 23, minute: 59, second: 58)
  )
  synth.header.sensitivity2 = 21.5
  for channel in VibChannel:
    synth.data[channel] = @[int16(-301 - ord(channel)), int16(601 + ord(channel))]
  synth.cycle[vvDriveRatio] = @[1.25'f32, 2.5'f32]
  synth.cycle[vvCycle2] = @[-3.75'f32, 4.5'f32]
  let bytes = synthVib(synth)
  let shot = parseVib(bytes)
  let headerBytes = bytes[0 ..< VibHeaderBytes]
  let magic =
    $char(shot.header.raw[0]) & char(shot.header.raw[1]) & char(shot.header.raw[2])
  header.checkField("magic", headerBytes, magic)
  header.checkField(
    "channelsPerFrame", headerBytes, uint8(shot.header.channelsPerFrame)
  )
  for name, value in fieldPairs(shot.header):
    when value is float32:
      header.checkField(name, headerBytes, value)
  for name, value in fieldPairs(shot.start):
    when name == "year":
      header.checkField(name, headerBytes, uint16(value))
    elif name != "nanosecond":
      header.checkField(name, headerBytes, uint8(value))
  for i in 0 ..< shot.frames:
    let base = VibHeaderBytes + i * VibFrameBytes
    for channel in VibChannel:
      frame.checkField(
        channel.symbolName,
        bytes.toOpenArray(base, base + VibFrameBytes - 1),
        shot.data[channel][i],
      )
    for channel in VibCycleValue:
      frame.checkField(
        channel.symbolName,
        bytes.toOpenArray(base, base + VibFrameBytes - 1),
        shot.cycle[channel][i],
      )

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

proc namedPages(api: string): seq[string] =
  ## The `docs/...md` paths that `api` names in its text: each word that starts with "docs/",
  ## with its folders, and a final "." left out.
  var at = api.find("docs/")
  while at >= 0:
    var stop = at
    while stop < api.len and (api[stop] in IdentChars or api[stop] in {'/', '.', '-'}):
      inc stop
    let path = api[at ..< stop].strip(trailing = true, chars = {'.'})
    if path.endsWith(".md"):
      result.add path
    at = api.find("docs/", stop)

proc checkPaths(root: string) =
  ## Every `docs/...md` file that docs/api.md names in its text is a file that exists.
  for path in readFile(root / "docs" / "api.md").namedPages:
    doAssert fileExists(root / path),
      "docs/api.md names " & path & ", which is not a file: a doc comment names it wrong"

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

const
  Ran = "every example ran"
  Starts = "== example " ## opens the output of each example
  Raised = "raised: " ## opens the line of an error raised
  Files = ["0001.VIB", "0002.VIB"]

proc writeInputs(folder: string) =
  ## The two files the examples read: linear sweeps whose trigger the fit finds.
  let later = VibTime(year: 2001, month: 2, day: 3, hour: 4, minute: 5, second: 18)
  createDir(folder)
  for (name, synth) in [
    (Files[0], SynthVib()),
    # Half the frames: it starts higher, to cross zero often enough for the fit.
    (Files[1], SynthVib(afterTrigger: 3000, startHz: 80, start: later)),
  ]:
    writeFile(folder / name, synthVib(synth))

proc freshModule(inputs, work: string): string =
  ## The module that readies the folder an example runs in, and reports each error raised.
  result = """
import std/os
import parseSEG, parseSSVIB

# Make the single-file references here, where the examples already need parseSEG.
for name in $FILES:
  let path = $INPUTS / name
  readVib(path).writeSegy(path & ".sgy",
    SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0)),
    VibWriteOptions(vendorLayout: false))

proc report(e: ref Exception): bool {.nimcall.} =
  if e.name != "ValueError": # parseSEG raises and catches it while it reads a vendor map
    echo $RAISED, e.name, ": ", e.msg
  true

proc fresh*(example: string) =
  globalRaiseHook = nil
  setCurrentDir($INPUTS)
  removeDir($WORK)
  createDir($WORK)
  for name in $FILES:
    copyFile($INPUTS / name, $WORK / name)
  setCurrentDir($WORK)
  echo $STARTS, example
  globalRaiseHook = report
""".multiReplace(
    ("$RAISED", Raised.escape),
    ("$STARTS", Starts.escape),
    ("$INPUTS", inputs.escape),
    ("$WORK", work.escape),
    ("$FILES", $Files),
  )

proc writeProgram(root, scratch: string, pages: seq[string]): seq[(string, Example)] =
  ## Writes examples.nim in `scratch`, which imports every example of `pages`, and returns them by
  ## the name of their module.
  var program = ""
  for page in pages:
    let where = page.relativePath(root)
    for k, ex in page.examples:
      # An imported module is not the main one: such a block would be skipped, and its faults with it.
      doAssert "isMainModule" notin ex.code,
        where & ", example " & $(k + 1) &
          ": leave `when isMainModule` out, its body would not be tried"
      doAssert ex.shown.anyIt(it.strip.len > 0),
        where & ", example " & $(k + 1) &
          ": show what it prints in a \"```text\" block after it"
      # The compiler and a stack trace name the module, and it names the page.
      let name =
        where.multiReplace(("/", "_"), ("\\", "_"), ("-", "_"), (".", "_")) & "_example" &
        $(k + 1)
      writeFile(scratch / name & ".nim", ex.code)
      writeFile(
        scratch / "before_" & name & ".nim",
        "import fresh\nfresh(" & name.escape & ")\n",
      )
      program.add "import before_" & name & "\nimport " & name & "\n"
      result.add (name, ex)
  program.add "echo \"" & Ran & "\"\n"
  writeFile(scratch / "examples.nim", program)

proc comparable(output: string): string =
  ## `output` with "/" between folders and at most six decimals to a number.
  var decimals = -1
  for c in output:
    if c == '.':
      decimals = 0
    elif c in Digits and decimals >= 0:
      inc decimals
    else:
      decimals = -1
    if decimals <= 6:
      result.add(if c == '\\': '/' else: c)

proc checkOutput(output: string, examples: seq[(string, Example)]) =
  ## Each example raised nothing and printed what its page shows.
  let parts = output.replace("\r\n", "\n").split(Starts)
  doAssert parts.len == examples.len + 1, "not every example ran:\n" & output
  for i, (name, ex) in examples:
    let printed = parts[i + 1]
    doAssert ("\n" & Raised) notin printed, name & " meets an error:\n" & printed
    for expected in ex.shown:
      doAssert expected.comparable in printed.comparable,
        name & " does not print what its page shows:\n" & expected & "but:\n" & printed

proc checkPython(root, scratch, inputs: string) =
  let docs = root / "docs"
  let readers = examples(docs / "format.md", python)
  doAssert readers.len == 1, "format.md should have one Python reader"
  let reader = readers[0]
  doAssert reader.code.strip.splitLines.len <= 25, "Python reader exceeds 25 lines"
  let expected = examples(docs / "guide" / "read-a-file.md")[0].shown[0].strip
  doAssert reader.shown.len == 1 and reader.shown[0].strip == expected,
    "format.md and the Nim reader should show the same output"

  let pythonExe = findExe("python3")
  if pythonExe.len == 0:
    echo "SKIP format.md Python reader: python3 is unavailable"
  else:
    let script = scratch / "read_vib.py"
    writeFile(script, reader.code)
    let (output, code) =
      execCmdEx(quoteShellCommand(@[pythonExe, script, inputs / Files[0]]))
    doAssert code == 0 and output.replace("\r\n", "\n").strip == expected,
      "format.md Python reader does not print what its page shows:\n" & output

    let otherKind = scratch / "other.VIB"
    writeFile(otherKind, synthVib(SynthVib(kindByte: 6)))
    let (refusal, status) =
      execCmdEx(quoteShellCommand(@[pythonExe, script, otherKind]))
    doAssert status != 0 and refusal.strip == "expected a .vib signature file",
      "format.md Python reader did not identify the other kind:\n" & refusal

proc tryLink(source, link: string): bool =
  ## Some systems do not allow the test to make links.
  try:
    createSymlink(source, link)
    result = true
  except OSError:
    result = false

proc removeFolderLink(path: string) =
  when defined(windows):
    # Recursive scratch cleanup uses removeFile on symlinks, which fails for folder links.
    if removeDirectoryW(newWideCString(path)) == 0:
      raiseOSError(osLastError(), path)
  else:
    removeFile(path)

proc compileDayFolder(scratch, code: string, paths: seq[string]): string =
  ## This example takes folders as arguments and calls quit, so it needs its own executable.
  let source = scratch / "dayfolder.nim"
  result = scratch / "dayfolder".addFileExt(ExeExt)
  writeFile(source, code)
  let (log, status) = execCmdEx(
    quoteShellCommand(
      @[getCurrentCompilerExe(), "c", "--hints:off", "--warnings:off"] & paths &
        @["--nimcache:" & scratch / "daycache", "-o:" & result, source]
    ),
    workingDir = scratch,
  )
  doAssert status == 0, "dayfolder does not compile:\n" & log

proc checkDayFolder(root, scratch, inputs: string, paths: seq[string]) =
  let programs = examples(root / "docs/guide/many-files.md", program, console)
  doAssert programs.len == 1, "mark the dayfolder example with ```nim program"
  let day = programs[0]
  doAssert day.shown.len == 3, "show all three dayfolder runs in ```console blocks"
  let exe = compileDayFolder(scratch, day.code, paths)

  proc run(expected: int, args: varargs[string]): string =
    let (output, code) =
      execCmdEx(quoteShellCommand(@[exe] & @args), workingDir = scratch)
    doAssert code == expected,
      "dayfolder " & args.join(" ") & " exited " & $code & ":\n" & output
    result = output.multiReplace(
      (expandFilename(scratch) & DirSep, ""), ("\r\n", "\n"), ("\\", "/")
    )

  let input = scratch / "day"
  let output = scratch / "segy"
  createDir(input / "unitA")
  createDir(input / "unitB")
  writeFile(input / "notes.txt", "ignored\n")
  writeFile(input / "unitA" / Files[0], synthVib(SynthVib()))
  writeFile(input / "unitB" / Files[0], synthVib(SynthVib(amplitude: 10000)))
  writeFile(input / "unitA/0002.Vib", synthVib(SynthVib(tailBytes: 9)))
  writeFile(input / "unitA/0003.vib", "")
  writeFile(input / "unitA/0004.vib", synthOtherKind(5))
  let first = run(1, "day", "segy")
  doAssert first == day.shown[0], "mixed folder:\n" & first
  let a = output / "unitA/0001.VIB.sgy"
  let b = output / "unitB/0001.VIB.sgy"
  let saved = (readFile(a), readFile(b))
  for path in walkDirRec(output):
    doAssert not path.endsWith(".part"), path
  let again = run(1, "day", "segy")
  doAssert again == day.shown[1], "repeat run:\n" & again
  doAssert saved == (readFile(a), readFile(b))

  # A year in the path must never become the controller serial in the header.
  let layout = "2026" / "Day031"
  let good = scratch / "good" / layout
  createDir(good)
  for name in Files:
    copyFile(inputs / name, good / name)
  let clean = run(0, "good", "segy")
  doAssert clean == day.shown[2], "complete folder:\n" & clean
  for name in Files:
    let sgy = name & ".sgy"
    doAssert readFile(output / layout / sgy) == readFile(inputs / sgy), name

  # A directory at the target makes the final move fail.
  createDir(scratch / "blocked" / layout / "0001.VIB.sgy")
  let blocked = run(1, "good", "blocked")
  doAssert blocked.count('\n') == 3 and "0001.VIB.sgy cannot be written: " in blocked,
    blocked
  doAssert blocked.endsWith("1 written, 1 refused\n")

  const usage =
    "usage: dayfolder <folder with the .vib files> <folder for the SEG-Y files>\n"
  doAssert run(1) == usage
  doAssert run(1, "day") == usage
  doAssert run(1, "missing", "unused") == usage
  doAssert run(1, good / Files[0], "unused") == usage
  createDir(scratch / "empty")
  doAssert run(1, "empty", "unused") ==
    "empty: no .vib file in it\n0 written, 1 refused\n"
  doAssert not dirExists(scratch / "unused")

  let links = scratch / "links"
  let folderLink = links / "folder"
  createDir(links)
  if tryLink(good / Files[0], links / "file.vib") and tryLink(good, folderLink):
    defer:
      removeFolderLink(folderLink)
    let linked = run(1, "links", "out")
    doAssert "links/folder: a link to a folder is not followed" in linked
    doAssert linked.endsWith("1 written, 1 refused\n")
    doAssert readFile(scratch / "out/file.vib.sgy") ==
      readFile(output / layout / "0001.VIB.sgy")
  doAssert not symlinkExists(folderLink), "folder link survived the links check"
  when defined(linux):
    let parentLink = scratch / "link"
    createDir(good / "child")
    if tryLink(good / "child", parentLink):
      defer:
        removeFolderLink(parentLink)
      let parent = run(0, "link/..", "parent")
      doAssert parent.endsWith("2 written, 0 refused\n")
      doAssert fileExists(scratch / "parent/0001.VIB.sgy")
    doAssert not symlinkExists(parentLink), "folder link survived the parent check"

proc runExamples(root: string, pages: seq[string]) =
  ## Compile the ordinary examples together, and the folder converter separately.
  # The dependencies, as nim.cfg gives them.
  var paths = @["--path:" & root / "src"]
  for line in lines(root / "nim.cfg"):
    if line.startsWith("--path:"):
      paths.add "--path:" & root / line["--path:".len .. ^1].strip(chars = {'"', ' '})

  let scratch = getTempDir() / "parseSSVIB-pages-" & $getCurrentProcessId()
  let inputs = scratch / "inputs"
  let work = scratch / "run"
  createDir(scratch)
  defer:
    removeDir(scratch)
  writeInputs(inputs)
  writeFile(scratch / "fresh.nim", freshModule(inputs, work))
  let examples = writeProgram(root, scratch, pages)
  putEnv("PARSESEG_VENDOR_PATH", root / "vendormaps")
  let (output, code) = execCmdEx(
    quoteShellCommand(
      @[getCurrentCompilerExe(), "r", "--hints:off", "--warnings:off"] & paths &
        @["--nimcache:" & scratch / "cache", scratch / "examples.nim"] &
        @Files # by name: `fresh` makes their folder the current one
    ),
    workingDir = scratch,
  )
  doAssert code == 0, "the examples of the pages fail:\n" & output
  # An example that calls `quit` ends the program, and those after it are not tried.
  doAssert output.strip.endsWith(Ran), "an example ends the program early:\n" & output
  checkOutput(output, examples)
  checkDayFolder(root, scratch, inputs, paths)
  checkPython(root, scratch, inputs)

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

  checkByteLayout(root / "docs" / "format.md")
  checkTool()
  checkPaths(root)
  checkApi(root)
  runExamples(root, pages)

when isMainModule:
  main()
