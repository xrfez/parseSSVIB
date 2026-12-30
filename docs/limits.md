# Limits, errors and common mistakes

## What the file does not say

Nothing here is guessed in silence: each is a default you can change.

| Choice | Default | Where to change it |
|---|---|---|
| Sample interval | 500 us, that of every file seen | `sampleIntervalUs` of the readers |
| Trigger | [estimated from the reference](guide/read-a-file.md#the-trigger) | `findTrigger = false`, `setTrigger(shot, time, frame)` |
| Time axis | [t = 0 at the trigger](guide/write-segy-segd.md#the-time-axis) | `VibWriteOptions.timeAxis = vaRecord` |
| Date and time in the headers | the second the recording began: not the time of t = 0, which is the trigger by default | `setTrigger` with the exact trigger time, on a shot that has a [trigger frame](guide/write-segy-segd.md#the-time-axis): then they are the time of t = 0 |
| Controller serial | none | `serial` of `writeSegyTo` and `writeSegdTo`; `VibWriteOptions.controllerSerial` for the path forms |
| File name | [serial, start second, `_vib`](guide/write-segy-segd.md#into-a-folder-under-a-name-made-for-you) | `writeSegy` and `writeSegd` take any path |
| Record number | the number of a `NNNN.VIB` file name, else 1 | `VibWriteOptions.record` |
| Units | [raw counts](guide/read-a-file.md#units) | `VibWriteOptions.units = vuPhysical` with `scale` |
| Which set gets the standard codes | set B | `VibWriteOptions.primary` |
| Paired `.dat` file number | none | `VibWriteOptions.datFileNumber` |
| Shot block in the file | [written](guide/write-segy-segd.md#the-shot-block) | `VibWriteOptions.vendorLayout` |
| External converter's 13 traces | [off](guide/write-segy-segd.md#the-external-converters-traces) | `VibWriteOptions.externalConverter` |

## What it does not do

- It does not write `.vib` files.
- It does not read `.dat` files: you take the trigger time and the file number from there.
- It does not decode the other kind of `.vib` file, with 6 values per record.
- It does not tell a copy cut at a frame's end from a stopped recording: the file states no
  length. `endsInSweep` is true for both.
- It writes no position, line or station: the file has none.

## What an error means

The decoder refuses any bytes that are not a signature record. It never raises a `Defect`, never
reads outside its input, and sizes its memory from the input's length.

Use `except VibError, IOError` to report errors per file and continue a batch.
`VibFormatError` and `VibWriteError` derive from `VibError`, a `ValueError`.
`VibDiagnosticsError` derives from `IOError`. To handle it separately, catch it first.

| Error | The message says | What happened | What to do |
|---|---|---|---|
| `VibFormatError` | the file is empty; it must start with VIB | not a `.vib` file | leave it out |
| `VibFormatError` | another kind; a kind not known | a `.vib` file, but not a signature record | leave it out |
| `VibFormatError` | the start time is not a valid date | the header is damaged | copy the file again |
| `VibFormatError` | larger than any .vib file | above 64 MiB (`MaxVibBytes`) | it is something else |
| `VibIncompleteError` | the header is cut short; the file holds no samples | the copy stopped early | copy the file again |
| `VibIncompleteError` | the file ends N bytes into a frame | the copy stopped early | copy it again, or read the whole frames with `allowIncomplete = true` |
| `IOError` | cannot read ...; cannot create ... | the file system refused | check the path, the rights and the space |
| `VibDiagnosticsError` | the writer's diagnostics | parseSEG finished the file and reported diagnostics | keep the file and review the diagnostics |
| `VibError` | the sample interval ... | not positive and finite | give a real interval |
| `VibError` | the trigger time ...; the trigger frame ... | not a date, or a frame outside the shot | check what you gave `setTrigger` |
| `VibError` | the controller serial must not be negative | `vibFileStem` needs a serial | give a serial of 0 or more |
| `VibError` | the first bytes of the file are missing | `parseVibInfo(head, fileSize)` received too few header bytes | pass the first `min(fileSize, 47)` bytes |
| `VibError` | the ... constant is nan | `physical` or `scaleOf` needs a constant you did not give | give it in `VibScale` |
| `VibError` | the header's ... is ... | a weight or calibration in the header is not above 0 | that physical value cannot be computed |
| `VibError` | the baseplate and reaction-mass channels have ... samples | `groundForce` received channels of different lengths | pass a decoded shot with all samples |
| `VibWriteError` | in plain words | a shot or an option the writer cannot take | see below |

`VibIncompleteError` is a `VibFormatError`: catch it first when you treat it differently. `offset`
holds the byte where the problem is, or -1. From `readVib`, `readVibInto` and `readVibInfo` the
message of both begins with the path of the file.

`VibWriteError` begins with the number of the file. The ones you may meet:

| The message says | What to do |
|---|---|
| the output file ... exists and is not overwritten | pass `overwrite = true`, or keep the file |
| the controller serial is ...: the file name needs it | give the controller's serial, 0 or more; `serialFromPath` gives -1 when the path has none |
| the vendor layout needs SEG-Y Rev 1 or later | `vendorLayout = false` for Rev 0 |
| the ... constant is nan ... (needed for physical units) | give the constant, or leave that channel out of `channels` |
| the header's weights are ... | `groundForce = {}` writes the file without the ground force |
| the sample interval ... is not a whole number of microseconds | write SEG-Y Rev 2 instead of SEG-D |
| the record number ... is above ... | SEG-D holds up to 16777215, SEG-Y up to 2147483647: give `record` |
| is not -1 or between 0 and 4294967294, which the shot block holds | a number in that range, or `vendorLayout = false` |
| the trigger time ... does not fit the shot block | check `shot.trigger`, or `vendorLayout = false` |
| the trigger frame ... is outside the shot's ... frames | `triggerFrame` from 0 to the shot's frames, or NaN for none |
| no trace is chosen: channels, cycle values and ground forces are empty | choose at least one of `channels`, `cycleValues` or `groundForce` |
| the shot holds no samples | give a shot that has frames |
| the sample interval ... us is not positive | check `sampleIntervalUs`: finite and above 0 (500 us in every file seen) |
| the sample interval ... us is above 65535.0, the most a SEG-Y interval field holds | check `sampleIntervalUs` (500 us in every file seen); neither SEG-Y nor SEG-D is written above 65535 us, though the message names SEG-Y only |
| the record number ... is negative | give `record` 0 or more, or -1 for the number of the file name (1 when it has none) |
| the external converter's traces are SEG-Y Rev 1 only: its trace codes 28 to 36 mean ... in Rev 2 | `revision` Rev 1 for `writeSegy`, or `externalConverter = false` |
| the external converter's traces are SEG-Y Rev 1 only: its trace codes mean something else in SEG-D | write SEG-Y Rev 1 instead of SEG-D, or `externalConverter = false` |
| the external converter's traces are SEG-Y Rev 1 only, not Rev 0 | use SEG-Y Rev 1, or set `externalConverter = false`. For `writeSegy` and `writeSegyTo` in Rev 0, also set `vendorLayout = false` |
| the converter's cut of ... frames is not between 0 and the shot's ... frames | give `converterCut`, a frame from 0 to the shot's last frame: its default -1 is refused |
| cannot be written as SEG-Y (or SEG-D): ... | parseSEG refused it; the rest is its reason |

## Common mistakes

**My program does not open the SEG-Y file.** See [Which file for which reader](guide/write-segy-segd.md#which-file-for-which-reader).

**Taking the start time for the trigger.** `start` is the second the recording began.

```nim fragment
let t0 = posixTime(shot.start)       # wrong: 0.30 to 1.41 s early in the files seen
shot.setTrigger(timeFromTheDatFile)  # right: then shot.trigger is the trigger
```

**Giving a trigger time to a shot without a trigger frame.** A pulse, a sweep that is not linear
and `findTrigger = false` leave no frame. t = 0 stays the first frame, and the date and time in the
headers the second the recording began; the file name and the shot block carry your time. Give a
frame only when you know it from elsewhere.

```nim fragment
shot.setTrigger(t)        # wrong without a frame: the headers still say shot.start
shot.setTrigger(t, frame) # right when you know the frame from elsewhere: the headers say t
```

**Using the trigger without asking whether there is one.** Without an estimate `triggerFrame` is
NaN, and every comparison with NaN is false.

```nim fragment
let first = int(shot.triggerFrame)   # wrong for a pulse
if shot.triggerSource != tsNone:     # right
  let first = int(shot.triggerFrame)
```

**Taking pound-counts for pounds-force.**

```nim fragment
let f = groundForce(shot)            # pound-counts: only the shape means something
let f = groundForce(shot, vsB, scale) # pounds-force, with your accMvPerCount in scale
```

**Taking `complete` for a whole recording.** It only says that the last frame is whole. Look at
`endsInSweep` too.

```nim fragment
if shot.complete: keep(shot)                           # wrong: a stopped sweep passes
if shot.complete and not shot.endsInSweep: keep(shot)  # right
```

**Pairing a `.dat` file by its time without the window.** `setTrigger` takes any valid date.

```nim fragment
shot.setTrigger(t)                                     # wrong when t is another sweep's
let w = shot.triggerWindow
if posixTime(t) >= w.lo and posixTime(t) <= w.hi:      # right
  shot.setTrigger(t)
```

**Writing over a file.** `writeSegy(path)` and `writeSegd(path)` replace it; `writeSegyTo` and
`writeSegdTo` refuse.

**Compiling with Nimble.** It stops in parseSEG 0.33.0 and earlier:
`leapseconds.nim(380, 35) Error: cannot open file: ../../../data/leapseconds.nif`.
Nimble does not install a file parseSEG reads. Use Atlas, as [Install](../README.md#install) shows.
