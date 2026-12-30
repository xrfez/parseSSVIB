# Many files

## A whole day's folder

This program writes one plain SEG-Y Rev 1 file per sweep. See
[Which file for which reader](write-segy-segd.md#which-file-for-which-reader) for reader
compatibility and [What an error means](../limits.md#what-an-error-means) for refusals.

```nim program
import std/[algorithm, os, strutils]
import parseSEG, parseSSVIB

let rev1 = SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0))
let plain = VibWriteOptions(vendorLayout: false)
var written, refused: int

proc refuse(path, why: string) =
  ## Says on stderr why `path` gives no file, and counts it.
  stderr.writeLine(if path in why: why else: path & ": " & why)
  inc refused

proc vibFiles(folder: string): seq[string] =
  ## The `.vib` files in `folder` and in the folders inside it.
  try:
    for kind, path in walkDir(folder, checkDir = true):
      case kind
      of pcDir: result.add vibFiles(path)
      of pcLinkToDir: # it can lead round in a circle
        refuse(path, "a link to a folder is not followed: convert that folder by itself")
      of pcFile, pcLinkToFile:
        if path.splitFile.ext.cmpIgnoreCase(".vib") == 0:
          result.add path
  except OSError as e:
    refuse(folder, "the folder cannot be read: " & osErrorMsg(OSErrorCode(e.errorCode)).strip)

if paramCount() != 2 or not dirExists(paramStr(1)):
  quit("usage: dayfolder <folder with the .vib files> <folder for the SEG-Y files>")
let folder = expandFilename(paramStr(1)) # the real path: `..` after a link misleads the walk
for path in sorted(vibFiles(folder)):
  # Named after the source file: nothing is made up, and no two files get one name.
  let target = paramStr(2) / path.relativePath(folder) & ".sgy"
  try:
    if fileExists(target):
      refuse(path, target & " exists and is not overwritten")
    else:
      let shot = readVib(path)
      createDir(target.parentDir)
      shot.writeSegy(target & ".part", rev1, plain) # a run cut off leaves no .sgy
      moveFile(target & ".part", target)
      echo path, " -> ", target
      inc written
  except OSError as e:
    refuse(path, target & " cannot be written: " & osErrorMsg(OSErrorCode(e.errorCode)).strip)
  except CatchableError as e:
    refuse(path, e.msg)
if written + refused == 0:
  refuse(folder, "no .vib file in it")
echo written, " written, ", refused, " refused"
quit(ord(refused > 0))
```

Save it as `dayfolder.nim` in the folder made in [Install](../../README.md#install) and run
`nim c -r -d:release dayfolder.nim /path/to/day /path/to/segy`.

The program searches the first folder and every folder inside it for files ending in
`.vib` (any case). A link to a file counts. Under the second folder it repeats each
source path and adds `.sgy`. For example, `day/unitA/0001.VIB` becomes
`segy/unitA/0001.VIB.sgy`. A run cut off during a write can leave a file with `.sgy.part`
in its name, which you can delete; an unfinished file never stands under the name `.sgy`.
(Killed in the middle, parseSEG's own temporary file stays: `0001.VIB.sgy.part.<random>.tmp`.)

Any folder layout works. The `.vib` file does not hold the controller number, and the
program never guesses it from folder names or puts it in the text header. For names
with the number and time, see
[Into a folder, under a name made for you](write-segy-segd.md#into-a-folder-under-a-name-made-for-you).

The program reports each refusal on one line of stderr and continues. It counts a file
it cannot convert, an output that already exists, a folder it cannot read and a link to
a folder as refusals. If the whole input tree has no `.vib` files and no other refusals,
it counts one refusal. The exit status is 0 only when nothing was refused.

Two days can have the same relative path, such as `0001.VIB`. The second run refuses
to overwrite the first day's output. Give each run its own output folder or run once
on the folder that holds both days.

Here two units recorded a sweep in the same second under the same name. One other
file is cut short, one is empty and one is of another kind. The program exits with
status 1. The paths below omit the common parent folder.

```console
day/unitA/0001.VIB -> segy/unitA/0001.VIB.sgy
day/unitA/0002.Vib: the file ends 9 bytes into a frame: a copy cut short
day/unitA/0003.vib: the file is empty: not a .vib file (it must start with VIB)
day/unitA/0004.vib: a .vib file of another kind (6 values per record, 36-byte records): not a signature record
day/unitB/0001.VIB -> segy/unitB/0001.VIB.sgy
2 written, 3 refused
```

Run it again with the same folders. Both outputs stay unchanged and the exit status is 1.

```console
day/unitA/0001.VIB: segy/unitA/0001.VIB.sgy exists and is not overwritten
day/unitA/0002.Vib: the file ends 9 bytes into a frame: a copy cut short
day/unitA/0003.vib: the file is empty: not a .vib file (it must start with VIB)
day/unitA/0004.vib: a .vib file of another kind (6 values per record, 36-byte records): not a signature record
day/unitB/0001.VIB: segy/unitB/0001.VIB.sgy exists and is not overwritten
0 written, 5 refused
```

With two complete files under `good/2026/Day031`, the exit status is 0.

```console
good/2026/Day031/0001.VIB -> segy/2026/Day031/0001.VIB.sgy
good/2026/Day031/0002.VIB -> segy/2026/Day031/0002.VIB.sgy
2 written, 0 refused
```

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
  except VibError, IOError:
    echo getCurrentExceptionMsg()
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
  except VibError, IOError:
    echo getCurrentExceptionMsg()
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
    except VibError, IOError:
      stderr.writeLine(getCurrentExceptionMsg())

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
If you catch `VibDiagnosticsError`, keep the finished file and review the writer's message.

## How fast it is

On GitHub's Linux machines in December 2026, which differ from run to run, decoding is 1700 to
2200 files a second, and 1400 to 1900 with the trigger fit. CI's job `linux` prints it on pushes
of code to `main` and `devel` (`nim bench`). Two runs: 2176 and 1864 (2026-12-25), 1725 and 1485
(2026-12-30). Those are synthetic files (12 s after the trigger, one in eight 4 s, and about 0.3 s
before it on top), already in the system's cache.
`nim bench`, in a checkout, prints files per second and MB/s for the info, the decode, and the
decode with the trigger fit. To measure with your own files:

```sh
nim c -d:release -r bench/bench.nim /path/to/your/files
```

It reports the second of two passes, so the files are in the system's cache and the numbers are
the decoder's, not the disk's.
