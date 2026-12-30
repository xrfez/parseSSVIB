# Many files

## A whole day's folder

This program writes one plain SEG-Y Rev 1 file per sweep into `segy`. See
[Which file for which reader](write-segy-segd.md#which-file-for-which-reader) for reader
compatibility and [What an error means](../limits.md#what-an-error-means) for refusals.

```nim
import std/[algorithm, exitprocs, os, strutils]
import parseSEG, parseSSVIB
let rev1 = SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0))
let plain = VibWriteOptions(vendorLayout: false)
var paths: seq[string] = @[]
var written, refused: int

proc collect(folder: string) =
  try:
    for kind, path in walkDir(folder, checkDir = true):
      case kind
      of pcDir: collect(path)
      of pcLinkToDir: # it can lead round in a circle
        stderr.writeLine(path, ": a link to a folder is not followed; name the folder itself")
        inc refused
      of pcFile, pcLinkToFile:
        if path.splitFile.ext.cmpIgnoreCase(".vib") == 0:
          paths.add(path)
  except OSError as e:
    stderr.writeLine(folder, ": ", osErrorMsg(OSErrorCode(e.errorCode)).strip)
    inc refused

for arg in commandLineParams():
  if dirExists(arg):
    collect(arg)
  else:
    paths.add(arg)
paths.sort()
for path in paths:
  try:
    let shot = readVib(path)
    let serial = serialFromPath(path.absolutePath.normalizedPath)
    if serial < 0:
      raise newException(ValueError, "controller serial missing. Use <serial>/<date>/")
    echo path.extractFilename, " -> ", shot.writeSegyTo("segy", serial, rev1, plain)
    inc written
  except CatchableError as e:
    let label = path & ": "
    let named = e.msg.startsWith(label) or e.msg.startsWith("cannot read " & label)
    stderr.writeLine(if named: "" else: label, e.msg)
    inc refused
if written == 0 and refused == 0:
  stderr.writeLine("No input files named or .vib files found")
else:
  echo written, " written, ", refused, " refused"
setProgramResult(ord(written == 0 or refused > 0))
```

The program searches folders recursively for files ending in `.vib` (ignoring case), and
takes a link to a file like the file. It tries every file named on the command line,
regardless of its extension, and counts a folder it cannot open, or a link to a folder
inside a folder it searches, as a refusal. With no files to try and no refusals, it prints
one line to stderr and exits with status 1.

With one complete file, one cut short, one empty file, and one of another kind, the
program exits with status 1.

```console
0001.VIB -> segy/1234_20010203T040506Z_vib.sgy
1234/20010203/0002.Vib: the file ends 9 bytes into a frame: a copy cut short
1234/20010203/0003.vib: the file is empty: not a .vib file (it must start with VIB)
1234/20010203/0004.vib: a .vib file of another kind (6 values per record, 36-byte records): not a signature record
1 written, 3 refused
```

On a repeat run, the program preserves the existing output and exits with status 1.

```console
1234/20010203/0001.VIB: vib file 1: the output file segy/1234_20010203T040506Z_vib.sgy exists and is not overwritten
1234/20010203/0002.Vib: the file ends 9 bytes into a frame: a copy cut short
1234/20010203/0003.vib: the file is empty: not a .vib file (it must start with VIB)
1234/20010203/0004.vib: a .vib file of another kind (6 values per record, 36-byte records): not a signature record
0 written, 4 refused
```

With two complete files in `0042/20010203/`, the program exits with status 0.

```text
0001.VIB -> segy/0042_20010203T040506Z_vib.sgy
0002.VIB -> segy/0042_20010203T040518Z_vib.sgy
2 written, 0 refused
```

Save it as `dayfolder.nim` and run `nim c -r -d:release dayfolder.nim /path/to/day`.
If your folders use a different layout, replace the `let serial = ...` line. For a folder of
one vibrator, paste its number:

```nim fragment
    let serial = 1234'i64 # the controller's own number
```

With several vibrators, run the program once for each vibrator's folder, with its number.

## List files without decoding them

`readVibInfo` reads the first 47 bytes of a file and gives a `VibInfo`: the header, the start
time, the frame count, and whether the last frame is whole.

```nim
import std/os
import parseSSVIB

for path in commandLineParams():
  try:
    let info = readVibInfo(path)
    echo path.extractFilename, "  ", info.start, "  ", info.frames, " frames"
    if not info.complete:
      echo "  ", info.incompleteWhy
  except VibFormatError, IOError:
    echo getCurrentExceptionMsg() # it names the path
```

```text
0001.VIB  2001-02-03T04:05:06.000000Z  6601 frames
0002.VIB  2001-02-03T04:05:18.000000Z  3601 frames
```

`parseVibInfo(head, fileSize)` does the same for bytes you hold.

## Tell a `.vib` from another file

`looksLikeVib(head)` wants the first 47 bytes and is true for a signature record with a valid
start date. `vibKind(head)` wants 4 bytes and tells `vkSignature` from `vkOther`, a `.vib` of
another kind (the one seen has 6 values per record), and from `vkNotVib`. Neither raises.

## Decode into the same memory

`readVibInto` fills a shot and a file buffer that you keep. After the first files both are
reused as they are, and decoding allocates nothing. `decodeInto(shot, bytes)` is the same for
bytes you hold.

```nim
import std/os
import parseSSVIB

var shot = VibShot()
var buffer: seq[byte] = @[]
for path in commandLineParams():
  try:
    readVibInto(path, shot, buffer)
    echo path.extractFilename, "  ", shot.len, " frames, trigger ", shot.triggerFrame
  except VibFormatError, IOError:
    echo getCurrentExceptionMsg() # it names the path
```

```text
0001.VIB  6601 frames, trigger 600.372810846889
0002.VIB  3601 frames, trigger 600.3704707379684
```

After an exception the shot holds nothing useful until the next file is decoded into it. A
trigger you set with `setTrigger` is forgotten with the next file.

When you do not need the trigger, `findTrigger = false` skips the fit.

## Several threads

Give each decoding thread its own shot and buffer:

```nim
import std/[atomics, os]
import parseSSVIB

var frames: Atomic[int]

proc decodeAll(paths: seq[string]) {.thread.} =
  var shot = VibShot()
  var buffer: seq[byte] = @[]
  for path in paths:
    try:
      readVibInto(path, shot, buffer)
      frames.atomicInc(shot.len)
    except VibFormatError, IOError:
      stderr.writeLine(getCurrentExceptionMsg()) # it names the path

var shares: array[4, seq[string]]
for i, path in commandLineParams():
  shares[i mod shares.len].add path

var workers: array[4, Thread[seq[string]]]
for i in 0 .. workers.high:
  createThread(workers[i], decodeAll, shares[i])
joinThreads(workers)
echo frames.load, " frames"
```

```text
10202 frames
```

`writeSegy`, `writeSegd`, `writeSegyTo` and `writeSegdTo` can be called from a `{.thread.}`
proc as they are. Several threads may read one `VibShot` at a time, as long as none changes it.

Who opens a parseSEG writer in a thread, to put [many shots in one file](#many-shots-in-one-file),
wraps `openSeismicWriter` and `close` in `{.cast(gcsafe).}:` until parseSEG marks them. The procs
of this library that append to it need nothing:

```nim fragment
{.cast(gcsafe).}:
  var w = openSeismicWriter(path, SegyOutputOptions()) # Rev 2.1
w.writeSegyTraces(shot, extHeader = true, major = 2)
{.cast(gcsafe).}:
  for problem in w.close():
    echo problem
```

## Many shots in one file

Open a parseSEG writer and hand it one shot after another, each with a record number of its own:

```nim
import std/os
import parseSEG
import parseSSVIB

var shots: seq[VibShot] = @[]
for path in commandLineParams():
  shots.add readVib(path)

if shots.len > 0:
  let text = withVibShotCard(@["all sweeps of the day"]) # card 37 announces the blocks
  var w = openSeismicWriter("day.sgy", SegyOutputOptions(text: text))
  for i, shot in shots: # every block goes in before the first trace
    w.addShotBlock(shot, VibWriteOptions(record: i + 1))
  for i, shot in shots:
    # SegyOutputOptions writes Rev 2.1: extHeader keeps the nanoseconds
    w.writeSegyTraces(shot, VibWriteOptions(record: i + 1), extHeader = true, major = 2)
  for problem in w.close():
    echo problem
  echo "day.sgy: ", shots.len, " records"
```

```text
day.sgy: 2 records
```

This is the default layout, Rev 2.1 with the [shot block](write-segy-segd.md#the-shot-block):
segyio and ObsPy refuse it.
[Which file for which reader](write-segy-segd.md#which-file-for-which-reader) has the call they open.

Give `addShotBlock` and `writeSegyTraces` the same options for a shot, or its block describes
other traces than the file has. To write without the blocks, and so without holding every shot in
memory, leave out `addShotBlock` and `withVibShotCard`.

For SEG-D use `writeSegdTraces`, which puts the block in itself. Open the writer with
`SegdOutputOptions(sampleIntervalUs: ..., numSamples: ...)`. All shots of the file must have
that many frames, and the record numbers must rise.

## Never replace a file

`writeSegyTo` and `writeSegdTo` claim the file name exclusively: of several writers after one name
exactly one gets it, and the others get a `VibWriteError`. While the file is being written, an
empty file stands at the name; a write that fails removes it. `overwrite = true` turns this off.
`writeSegy` and `writeSegd` replace a file without asking.

## How fast it is

`nim bench`, in a checkout, prints files per second and MB/s for the info, the decode, and the
decode with the trigger fit. To measure with your own files:

```sh
nim c -d:release -r bench/bench.nim /path/to/your/files
```

It reports the second of two passes, so the files are in the system's cache and the numbers are
the decoder's, not the disk's.
