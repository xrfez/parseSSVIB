# Write a shot as SEG-Y or SEG-D

## To a path of your choice

The SEG-Y example writes plain Rev 1. See [Which file for which reader](#which-file-for-which-reader)
for the readers checked with this layout and the metadata it leaves out.

```nim
import std/os
import parseSEG
import parseSSVIB

for path in commandLineParams():
  let shot = readVib(path)
  let rev1 = SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0))
  shot.writeSegy(path.changeFileExt("sgy"), rev1, VibWriteOptions(vendorLayout: false))
  shot.writeSegd(path.changeFileExt("sgd")) # SEG-D Rev 3.0
  echo "wrote SEG-Y and SEG-D for ", path.extractFilename
```

```text
wrote SEG-Y and SEG-D for 0001.VIB
```

`writeSegy` and `writeSegd` **replace** a file that is there. The samples are 32-bit floats.
`SegyOutputOptions` is parseSEG's: import parseSEG when you use it. `VibWriteOptions` is this
library's and chooses the traces, the units and the time axis.

## Which file for which reader

Checked on 2026-12-29 with a synthetic shot written as a 10-trace SEG-Y file in each layout.
The samples of all ten traces, nine recorded channels and the computed ground force, and each
trace's sample interval were equal in every file a reader opened.

| SEG-Y layout | segyio 1.9.16 | ObsPy 1.5.2 |
|---|---|---|
| Rev 1, `vendorLayout: false` (plain) | Opens | Opens |
| Rev 0, `vendorLayout: false` (plain) | Opens | Opens |
| Rev 1 with the shot block | Opens | Refuses |
| Rev 2.1 with the shot block (default) | Refuses | Refuses |
| Rev 2.1, `vendorLayout: false` | Refuses | Refuses |

For both Rev 2.1 layouts, segyio reports “trace count inconsistent with file size”. Each trace has
a second 240-byte header. For every layout it refuses, ObsPy reports “Extended textual headers
are not yet supported”.

`vendorLayout: false` omits the [shot block](#the-shot-block), which holds every decoded non-sample
value by field name. Rev 1 keeps clock time to whole seconds, dropping any fraction of the second. See
[The time axis](#the-time-axis) for the timing fields and [SEG-Y Rev 0](#seg-y-rev-0) for the
older revision's limits. All layouts preserve the same samples and signs.

Without the shot block the text header this library writes still holds the trigger frame when it is
known, the units and the trace list; a text of your own holds what you put there.
Lost with it are the weights, the factor and mean of each trace (the text header names the scale
constants for physical units and for the external converter only) and the file's 47 header bytes.
The block is binary; the [vendor maps](../../vendormaps/README.md) decode it by field name.

## Into a folder, under a name made for you

```nim
import std/os
import parseSSVIB

for path in commandLineParams():
  let shot = readVib(path)
  var serial = serialFromPath(path) # from <serial>/<date>/NNNN.VIB, else -1
  if serial < 0:
    serial = 42 # the file does not hold the controller's serial: say it
  try:
    echo shot.writeSegyTo("out", serial)
    echo shot.writeSegdTo("out", serial)
  except VibWriteError as e:
    echo e.msg # also when the file is there already
```

```text
out/0042_20010203T040506Z_vib.sgy
out/0042_20010203T040506Z_vib.sgd
```

This is the default layout, Rev 2.1 with the [shot block](#the-shot-block): segyio and ObsPy refuse it.
[Which file for which reader](#which-file-for-which-reader) has the call they open.

The name is the serial in four digits, the second the recording began, and `_vib`. When you gave
the exact trigger time ([setTrigger](read-a-file.md#the-trigger)) the name carries that instead:
`0042_20010203T040506.789000000Z_vib`, the `.dat` file's name plus `_vib`, so the two sort
together. `vibFileStem` gives the name alone. The folder is made when it is missing. A file that
exists is refused unless you pass `overwrite = true`.

`serialFromPath` takes a folder named by exactly four digits, two levels above the file. A year
folder such as `2023` is four digits too: check that your folders have that layout.

## Traces, codes and types

By default a file gets the nine channels and the ground force of set B: ten traces.

| Trace | SEG-Y code | SEG-D type |
|---|---|---|
| reference | 21 | 0x96 (0x98 with `segdReference = sctSourceRefPilot`) |
| baseplate B, reaction mass B | 19, 18 | 0x95, 0x99 |
| baseplate A, reaction mass A | 257, 258 | 0x97 |
| torque motor | 261 | 0x97 |
| valve displacement | 262 | 0x9B |
| mass displacement | 263 | 0x97 |
| drive output | 264 | 0x9A |
| the two per-cycle values (`cycleValues = true`) | 265, 266 | 0x97 |
| ground force B, computed | 20 | 0x93 |
| ground force A, computed (`groundForce = {vsA, vsB}`) | 267 | 0x97 |

`primary = vsA` gives set A the standard codes and types: baseplate A 19, reaction mass A 18 and
ground force A 20. Set B then gets 259, 260 and 267, all of type 0x97.

SEG-Y gives codes above 22 no status, so those traces carry status unknown; parseSEG then keeps
the code. The code of a column that has no standard one is 256 plus its column number
(the reference is column 0).

```nim
import std/os
import parseSSVIB

let options = VibWriteOptions(
  channels: {vcReference, vcBaseplateB, vcMassB}, # the rest is left out
  groundForce: {vsB},
  traceOrder: voForces,
  record: 7001,
)

for path in commandLineParams():
  let written = path.changeFileExt("forces.sgy")
  readVib(path).writeSegy(written, vib = options)
  echo written.extractFilename, ": record ", options.record
```

```text
0001.forces.sgy: record 7001
```

This is the default layout, Rev 2.1 with the [shot block](#the-shot-block): segyio and ObsPy refuse it.
[Which file for which reader](#which-file-for-which-reader) has the call they open.

**Units.** Counts by default, and pound-counts for the ground force. `units = vuPhysical` with
your constants in `scale` writes [physical values](read-a-file.md#units). `removeMean = true`
takes the mean off each column first.

**Record number.** `record`, else the number in the file name `NNNN.VIB`, else 1.

## Trace order

The SEG-Y trace number, and the SEG-D channel number, is the position of the trace: 1, 2, ... in
the order written. The codes and the samples follow their column in either order.

- `voFile` (the default): the chosen channels in the order of the table in
  [The channels](read-a-file.md#the-channels), then the per-cycle values, then the ground forces,
  the primary set's first.
- `voForces`: by role, in the order of a `.dat` file's channels. The reference; the primary set's
  reaction mass, baseplate and ground force; the other set's the same three; torque motor, valve,
  mass displacement, drive; the per-cycle values.

A trace that is not chosen is left out, and the rest keep their order and close up. With the
defaults:

| Position | `voFile` | `voForces` |
|---|---|---|
| 1 | reference | reference |
| 2 | baseplate A | reaction mass B |
| 3 | reaction mass A | baseplate B |
| 4 | baseplate B | ground force B |
| 5 | reaction mass B | reaction mass A |
| 6 | torque motor | baseplate A |
| 7 | valve | torque motor |
| 8 | mass displacement | valve |
| 9 | drive | mass displacement |
| 10 | ground force B | drive |

## The time axis

By default t = 0 is the trigger, and the samples before it have negative times: the time of
sample 0 is minus the trigger frame times the interval. With `timeAxis = vaRecord`, and for a shot
without a trigger frame, t = 0 is the first frame.

How exactly each format holds the two times:

| Format | Time of sample 0 | Clock time |
|---|---|---|
| SEG-Y Rev 2 | a 16-bit delay with a scalar, in the steps below | nanoseconds |
| SEG-Y Rev 1 | the same | whole seconds: a fraction is dropped |
| SEG-Y Rev 0 | whole milliseconds, up to 0.5 ms off | whole seconds: a fraction is dropped |
| SEG-D Rev 3 | microseconds | microseconds |

| Pre-trigger | Step of the SEG-Y delay | At most off by | Trigger frame at 500 us |
|---|---|---|---|
| up to 32.767 ms | 0.001 ms | 0.0005 ms | up to 65 |
| up to 327.67 ms | 0.01 ms | 0.005 ms | up to 655 |
| up to 3276.7 ms | 0.1 ms | 0.05 ms (0.1 frame) | up to 6553 |
| up to 32767 ms | 1 ms | 0.5 ms (1 frame) | up to 65534 |
| up to 327670 ms | 10 ms | 5 ms (10 frames) | up to 655340 |

The [shot block](#the-shot-block) holds the trigger frame and the time of sample 0 as `float64`.
The SEG-Y text header holds the trigger frame to three decimals and says where it came from.

**Clock time.** The date and time in the headers are the time of t = 0 only when you gave the
trigger time with `setTrigger` and the shot has a trigger frame. In every other case they are the
second the recording began, which is the time of no sample.

| Trigger time (`setTrigger`) | Trigger frame | `timeAxis` | t = 0 is | Date and time in the headers | Is that the time of t = 0? | File name has | Shot block | SEG-Y text header |
|---|---|---|---|---|---|---|---|---|
| not given | estimated | `vaTrigger` (the default) | the trigger | the second the recording began | no: the trigger is 0.30 to 1.41 s later in the files seen | the start second | the start second; trigger time "no" | "t = 0 is the trigger: sample 0 is before it", "date/time is the second the recording began, not the trigger" |
| not given | any, or none | `vaRecord`, or no frame | the first frame | the second the recording began | no: the first frame is 0.016 to 1.005 s later in the files seen | the start second | the start second; trigger time "no" | "t = 0 is the first frame", the same date/time line |
| given | estimated or given | `vaTrigger` | the trigger | the trigger time | yes (Rev 1 and Rev 0: its whole second) | the trigger time, 9 decimals | the trigger time, twice | "date/time is the trigger time, given by the caller (from the .dat file)" |
| given | estimated or given | `vaRecord` | the first frame | the trigger time minus the pre-trigger | yes (Rev 1 and Rev 0: its whole second) | the trigger time, so later than the headers by the pre-trigger | that time, and the trigger time | "date/time is the trigger time minus the trigger frame, given by the caller (from the .dat file)" |
| given | none | either | the first frame | the second the recording began | no | the trigger time, 9 decimals | the start second, and the trigger time | "no trigger frame: t = 0 is the first frame", "date/time is the second the recording began, not the trigger" |

SEG-D has no text header and a text header of your own replaces these lines: there only the shot
block says which row a file is, when the file has one (`vendorLayout`, never Rev 0). Otherwise
nothing in the file says it. The [vendor maps](../../vendormaps/README.md) name the headers' date
and time `timeZeroSeconds` and `timeZeroNanosecond`; they are the time of t = 0 in rows 3 and 4
only.

## SEG-Y Rev 0

Rev 0 knows trace codes 1 to 8 only. The writers keep the codes in the file anyway: the traces'
status is unknown, which parseSEG writes together with the code. A reader that checks codes
against Rev 0 sees those above 8 as undefined. Rev 0 has no extended textual header, so it needs
`vendorLayout = false`, and `externalConverter` is refused.
See [Which file for which reader](#which-file-for-which-reader) for the checks with plain Rev 0.

## SEG-D channel sets

SEG-D gets one channel set per channel type, in the order the types first appear. Several traces
share a type (0x97 above), so a reader that goes by sets sees the traces grouped by type. The
channel number of each trace, its position in the order written, identifies the column. SEG-D has
no free text here: an incomplete recording is flagged in the shot block only.

## The shot block

A file carries one 1280-byte block per record with every value of the record that is not a
sample:

- the decoded frame count, trigger and sweep fit, and the date and time of the headers;
- what you supplied: record number, controller serial, the paired `.dat` file number, the trigger
  time;
- the options the traces were written with;
- a table of the traces: what each is, its codes and unit, and the factor and mean that turn the
  counts into the written samples;
- the file's 47 header bytes, verbatim.

It is on by default. The trace headers and the samples are the same with it or without; the count of
extended text headers and card 37 of the text header differ. See
[Which file for which reader](#which-file-for-which-reader) for reader support with and without it.

**Where it is.** In SEG-Y it is the binary stanza `parseSSVIB:Shot v1` of the extended textual
header (Rev 1 and later). Card 37 of the text header reads `PARSESSVIB SHOT STANZAS VERSION 1
(MAP PARSESSVIB-SEGY-1)`, which is how the map finds it. In SEG-D it is the record's external
header, 40 blocks of 32 bytes, starting with `SSVIBSHT`. `shotBlock(shot, options)` gives the
bytes.

**Reading it back.** The [vendor maps](../../vendormaps/README.md) `parseSSVIB-segy-1.nif` and
`parseSSVIB-segd-1.nif` decode it by field name through parseSEG. Put the folder `vendormaps/` of
this repository in `PARSESEG_VENDOR_PATH`, or name it to `loadVendorMaps`:

```nim
import std/os
import parseSEG
import parseSSVIB

var maps: VendorRegistry
var log: DiagLog
maps.loadVendorMaps(vendorSearchPath(), log) # reads PARSESEG_VENDOR_PATH

for path in commandLineParams():
  let written = path.changeFileExt("block.sgy")
  readVib(path).writeSegy(written)
  var f = openSeismic(written)
  let decoded = maps.decodeVendorAreas(f.index.segy, log)
  if decoded.len == 0:
    echo "no vendor map found: set PARSESEG_VENDOR_PATH"
  for shot in decoded:
    echo shot.name
    for field in ["record", "triggerFrame", "baseplateLb", "traceCode[0]"]:
      if field in shot: # a value that was not given is left out
        echo "  ", field, " = ", shot[field].toFloat
  f.close()
```

```text
parseSSVIBShot
  record = 1.0
  triggerFrame = 600.372810846889
  baseplateLb = 6000.0
  traceCode[0] = 21.0
```

This is the default layout, Rev 2.1 with the [shot block](#the-shot-block): segyio and ObsPy refuse it.
[Which file for which reader](#which-file-for-which-reader) has the call they open.

**What "unknown" looks like.** An integer that was not given (the file name's number, the serial,
the `.dat` file number) is 0xFFFFFFFF, and the map leaves it out. A float is NaN, also a constant
of `scale` you did not give. The trigger date and time are absent when `triggerKnown` is 0. The
words of `incompleteWhy` are cut at the last space within 76 characters.

**Bytes.** The block is big-endian whatever the SEG-Y byte order. The header inside it is the
file's own bytes, little-endian, decoded in place.

**What it refuses.** A value the block cannot hold (a number above 32 bits, a trigger time out of
range) is a `VibWriteError` while `vendorLayout` is on. `datFileNumber` is written as you give it
and never looked up.

## Polarity

Samples and the computed ground force are written exactly as recorded. No option flips or aligns a
sign: polarity is one of the things a QC checks. The trace table in the shot block says how each
sample was made from the counts, and holds no flipped sign either. A ground force is named as
computed, and the text header gives its formula.

## The external converter's traces

Some sites use an external converter that writes 13 traces. `externalConverter = true` writes the
same traces instead of the choice above, in SEG-Y Rev 1 only: its codes 28 to 36 mean other things
in Rev 2. The codes are 21 reference; 19, 18, 20 baseplate, reaction mass and their sum of set A;
29, 28, 30 the same of set B; 33 torque motor; 34 valve; 35 mass displacement; 36 drive; 1 and 1
the per-cycle values. The mean of every column is removed. The four constants of `scale` and the
number of frames it drops from the start, `converterCut`, are yours to give: the library has no
built-in values.
