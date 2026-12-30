# parseSSVIB: the API

Everything `import parseSSVIB` gives you. Written by `nim apidoc` from the doc comments in `src/`: change those, not this page.
`SegyOutputOptions`, `SeismicWriter`, `SegdChannelType`, `TraceKeys` and other types that are not on this page are parseSEG's; `DefaultIntervalUs` is 500 us.
For tasks and examples start at [index.md](index.md).

## parseSSVIB/decode

### `vibKind`

```nim fragment
func vibKind(head: openArray[byte]): VibKind
```

The kind of file that starts with `head` (4 bytes are enough): `vkSignature` for `VIB` and 11, `vkOther` for `VIB` and another number, `vkNotVib` for anything else, also a `head` shorter than 4 bytes. Never raises.

### `looksLikeVib`

```nim fragment
func looksLikeVib(head: openArray[byte]): bool
```

True when `head` starts as a signature record: `VIB`, 11, at least 47 bytes and a valid start date and time. Never raises. For a file list that only has the start of each file.

### `posixSeconds`

```nim fragment
func posixSeconds(t: VibTime): int64
```

UTC POSIX seconds of `t`, without its nanoseconds. Exact.

### `posixTime`

```nim fragment
func posixTime(t: VibTime): float64
```

UTC POSIX seconds of `t`, with its nanoseconds as a fraction (a `float64` holds about 0.2 microseconds of a time near now: keep `t` where an exact time matters).

### `toTime`

```nim fragment
func toTime(t: VibTime): Time
```

Converts a valid UTC date and time to `std/times.Time` at nanosecond precision. Second 60 becomes second 0 of the next minute, with the same nanoseconds. An invalid date gives a meaningless time. Check `triggerKnown` before converting a shot's `trigger`.

### `toVibTime`

```nim fragment
func toVibTime(t: Time): VibTime
```

Converts `t` to a UTC date and time, preserving its nanoseconds. This includes dates before 1970 and after 9999, which `setTrigger` refuses.

### `$`

```nim fragment
func `$`(t: VibTime): string
```

ISO 8601 with microseconds, `2001-02-03T04:05:06.789000Z`.

### `vibFileStem`

```nim fragment
func vibFileStem(s: VibShot; serial: int64): string
```

A file name (without extension) for output made from `s`: the controller's serial, zero-padded to four digits (a serial above 9999 gives a wider stem), the time and `_vib`. The serial is not in the file: the caller says it (see `serialFromPath`, or the `.dat` file of the sweep). With the trigger time known (`setTrigger`) the stem has it to the nanosecond, as the `.dat` file's name has it, plus `_vib`, so the two sort together and never collide: `0042_20010203T040506.789000000Z_vib`. Without it, the second the recording began: `0042_20010203T040506Z_vib`. Holds no character Windows forbids. Raises `VibError` for a negative serial.

### `serialFromPath`

```nim fragment
func serialFromPath(path: string): int64
```

The number in the name of the folder two levels above the file, for the layout controllers' folders have (`<serial>/<date>/NNNN.VIB`): a folder named by exactly four digits. -1 when the folder is named otherwise (a year folder `2023` is four digits too: the caller checks the layout). A convenience: the caller decides what the serial is.

### `nameNumberOf`

```nim fragment
func nameNumberOf(path: string): int64
```

The digits of a `NNNN.VIB` file name (1 to 9 digits; the extension in any case), else -1. The controller counts its `.vib` files with them.

### `len`

```nim fragment
func len(s: VibShot): int
```

Frames present.

### `samples`

```nim fragment
func samples(s: VibShot; c: VibChannel): seq[float32]
```

The counts of channel `c` as `float32`; every 16-bit count is exact.

### `samples`

```nim fragment
func samples(s: VibShot; v: VibCycleValue): seq[float32]
```

The per-cycle value `v` as stored.

### `hasTrigger`

```nim fragment
func hasTrigger(s: VibShot): bool
```

True when the shot has a trigger frame, estimated or supplied by the caller.

### `triggerWindow`

```nim fragment
func triggerWindow(s: VibShot): tuple[lo, hi: float64]
```

The POSIX seconds the trigger lies in, for pairing the file with the `.dat` of its sweep. With a trigger frame known: the start second plus the frame times the interval, plus 0 to 1.02 s (the first frame lies 0.016 to 1.005 s after the start second in every file seen). Without one: the start second plus 0.2 to 1.5 s (the trigger lay 0.30 to 1.41 s after it).

### `inTriggerWindow`

```nim fragment
func inTriggerWindow(s: VibShot; t: VibTime): bool
```

True when `posixTime(t)` lies within `triggerWindow(s)`, including both ends. For dates near now, the ends are accurate to about a microsecond.

### `setTriggerFrame`

```nim fragment
proc setTriggerFrame(s: var VibShot; frame: float64)
```

Sets the fractional trigger frame, with source `tsGiven` and NaN uncertainty. Raises `VibError` if `frame` is NaN or outside 0 to `s.len`, inclusive.

### `setTrigger`

```nim fragment
proc setTrigger(s: var VibShot; t: VibTime; frame = NaN)
```

Records the trigger time from elsewhere (the `.dat` file of the sweep): `t`, UTC. The time may fall outside the shot's `triggerWindow`. `frame` is the trigger as a fractional frame and replaces the estimate (source `tsGiven`, no uncertainty); NaN keeps the estimate. Raises `VibError` for a time that is not a valid date, or a frame beyond the shot's frames or below 0.

### `parseVibInfo`

```nim fragment
proc parseVibInfo(head: openArray[byte]; fileSize: int64;
                  sampleIntervalUs = DefaultIntervalUs): VibInfo
```

Everything about a file but its samples, from `head` (its first `min(fileSize, 47)` bytes at least) and the file's size. A file that ends inside a frame is not refused: `complete` is false with the reason in words. Raises `VibFormatError` for bytes that are not a signature record or a size above `MaxVibBytes`, its child `VibIncompleteError` for a header cut short or a file without a frame, and `VibError` for a `head` too short or an interval (500 us by default) that is not positive and finite.

### `parseVibInfo`

```nim fragment
proc parseVibInfo(data: openArray[byte]; sampleIntervalUs = DefaultIntervalUs): VibInfo
```

`parseVibInfo` of a whole file held in memory (500 us by default). Raises `VibFormatError` for bytes that are not a signature record, `VibIncompleteError` for a header cut short or no frame, `VibError` for an interval not positive and finite.

### `readVibInfo`

```nim fragment
proc readVibInfo(path: string; sampleIntervalUs = DefaultIntervalUs): VibInfo
```

The `VibInfo` of the file at `path`, reading its first 47 bytes and nothing else (see `parseVibInfo`); `nameNumber` is set from the name. Raises `VibFormatError` for a file that is not a signature record or is larger than `MaxVibBytes`, `VibIncompleteError` for a header cut short or no frame (the message of both begins with `path`), `IOError` with the path for a file that cannot be read, and `VibError` for an interval (500 us by default) that is not positive and finite.

### `decodeInto`

```nim fragment
proc decodeInto(s: var VibShot; data: openArray[byte]; allowIncomplete = false;
                sampleIntervalUs = DefaultIntervalUs; findTrigger = true)
```

Decodes the bytes of a `.vib` file into `s`, which a caller keeps between files: its sample arrays are reused, so after the first few files nothing is allocated (the sweep fit allocates nothing either). `s` holds nothing useful after an exception.

Raises `VibFormatError` for bytes that are not a signature record (the message says what: empty, not `VIB`, another kind, a start time that is no date, larger than `MaxVibBytes`) and `VibIncompleteError` for a header cut short, a file without a frame, or a file that ends inside a frame, unless `allowIncomplete` is set: then such a file gives the whole frames (`complete = false`, `incompleteWhy` in words). `VibError` for an interval (500 us by default) that is not positive and finite. No input makes it raise a `Defect` or allocate more than a small multiple of `data.len`.

With `findTrigger` the sweep is fitted to the reference: a valid fit sets `triggerFrame` (with `triggerSigmaFrames`) and `triggerSource = tsEstimated`; `sweep` holds the fit either way. `endsInSweep` is always set.

### `parseVib`

```nim fragment
proc parseVib(data: openArray[byte]; allowIncomplete = false;
              sampleIntervalUs = DefaultIntervalUs; findTrigger = true): VibShot
```

Decodes the bytes of a `.vib` file; see `decodeInto`. The file does not state the interval of its frames: 500 us by default, as in every file seen. Raises `VibFormatError` for bytes that are not a signature record, `VibIncompleteError` for a file cut short (with `allowIncomplete` only when it has no whole frame), and `VibError` for an interval that is not positive and finite.

### `readVibInto`

```nim fragment
proc readVibInto(path: string; s: var VibShot; buffer: var seq[byte];
                 allowIncomplete = false; sampleIntervalUs = DefaultIntervalUs;
                 findTrigger = true)
```

Reads the file at `path` into `buffer` (which the caller keeps for the next file) and decodes it into `s`; see `decodeInto`. Sets `nameNumber` from the name. Raises `VibFormatError` for a file that is not a signature record, or larger than `MaxVibBytes` (before it is read), `VibIncompleteError` for one cut short (with `allowIncomplete` only when it has no whole frame), the message of both beginning with `path`; `IOError` with the path for one that cannot be read, `VibError` for an interval (500 us by default) not positive and finite.

### `readVib`

```nim fragment
proc readVib(path: string; allowIncomplete = false;
             sampleIntervalUs = DefaultIntervalUs; findTrigger = true): VibShot
```

Reads and decodes the file at `path`; `nameNumber` is set from the name, the interval is 500 us by default. Raises `VibFormatError`, `VibIncompleteError` and `VibError` as `parseVib` does, `VibFormatError` also for a file larger than `MaxVibBytes`, and `IOError` for one that cannot be read. The messages of `VibFormatError` and `VibIncompleteError` begin with `path`, that of `IOError` names it; a plain `VibError`, for the interval, names no file.

## parseSSVIB/sweep

### `MinCrossings`

```nim fragment
MinCrossings = 200
```

a reference with fewer zero crossings gives no estimate

### `MaxResidualCycles`

```nim fragment
MaxResidualCycles = 0.05
```

a larger phase residual of any crossing gives none

### `TailFrames`

```nim fragment
TailFrames = 40
```

`endsInSweep` looks at this many last frames

### `MinIntervalUs`

```nim fragment
MinIntervalUs = 0.01
```

a smaller interval gives no fit

### `fitSweep`

```nim fragment
func fitSweep(reference: openArray[int16]; intervalUs = 500.0): VibSweep
```

Fits a linear sweep to the zero crossings of `reference` (any 16-bit channel that holds the sweep; the interval of its frames is `intervalUs`). With `K` crossings the phase of crossing `k` is set to `k / 2` cycles and a quadratic in the crossing's position is fitted by least squares; its root nearest the first crossing is `triggerFrame`, the slope there `startHz` and twice the curvature `rateHzPerS`.

`valid` needs at least `MinCrossings` crossings, a largest phase residual of at most `MaxResidualCycles`, an increasing phase and a root between frame 0 and the first crossing; otherwise `valid` is false and the numbers are NaN (`crossings` and the residuals are kept when they were found). A reference that starts with a negative half-cycle is fitted like one that starts positive.

Assumptions: a clean reference at full scale (the controllers seen have a few counts of noise at most, and a reference with more noise near zero makes extra crossings that break the count, so the fit is then refused or wrong), and a sweep that is long enough: a short logarithmic sweep can pass the residual limit and still put the trigger a few frames off. `triggerSigmaFrames` is the fit's formal error. It does not include a constant offset of up to about 0.02 frames that a controller's reference can have against the trigger, so the actual scatter is wider than the stated sigma. Never raises: an interval that is not finite, below 0.01 us or not positive gives an invalid fit.

### `endsInSweep`

```nim fragment
func endsInSweep(reference: openArray[int16]): bool
```

True when the record stops inside the sweep: the largest magnitude in the last `TailFrames` frames is above a quarter of the largest in the whole reference (0.999 of it in the one stopped recording seen, at most 0.05 in the others). A reference that is all zeros does not end in a sweep. A file cut at a frame boundary looks the same as a stopped recording.

## parseSSVIB/toseg

### `VibShotBlockBytes`

```nim fragment
VibShotBlockBytes = 1280
```

the size of the shot block (40 SEG-D blocks of 32 bytes)

### `VibShotMagic`

```nim fragment
VibShotMagic = "SSVIBSHT"
```

its first eight bytes, which the SEG-D map recognises it by

### `VibShotCardText`

```nim fragment
VibShotCardText = "PARSESSVIB SHOT STANZAS VERSION 1 (MAP PARSESSVIB-SEGY-1)"
```

Card 37 of a SEG-Y file written with `vendorLayout`: what the vendor map `parseSSVIB-segy-1` recognises the file by.

### `VibDiagnosticsError`

```nim fragment
VibDiagnosticsError = object of IOError
```

parseSEG reported diagnostics after finishing the file. Keep the file and review the diagnostics in the message.

### `shotBlock`

```nim fragment
proc shotBlock(s: VibShot; opts: VibWriteOptions): seq[byte]
```

The 1280-byte shot block of `s` written with `opts`: every value of the record that is not a sample (the decoded frame count, trigger and sweep fit, the caller's record number, serial and `.dat` file number, the options), a table of the traces written (what each is, its codes, unit, factor and mean) and the file's 47 header bytes, verbatim. Big-endian, laid out as the vendor maps in `vendormaps/` say (byte 1 `VibShotMagic`, layout version 1, block length 1280). An integer that is not known is 0xFFFFFFFF, a float NaN, the trigger time zeros (with `triggerKnown` 0); unused bytes are 0, and the 76 of `incompleteWhy` are blanks after the words, cut at the last space. The samples are not in it, and no sign is changed anywhere. Raises `VibWriteError` for options `writeSegy` refuses or a value the block cannot hold.

### `writeSegyTraces`

```nim fragment
proc writeSegyTraces(w: var SeismicWriter; s: VibShot; opts = VibWriteOptions();
                     extHeader = false; major = 1)
```

Appends the traces of `s` to the open SEG-Y writer `w`: one record. `major` is the writer's SEG-Y revision (0, 1 or 2; `extHeader` means 2): Rev 0 knows trace codes 1 to 8 only, and the traces' status is set so that parseSEG still keeps the codes. `extHeader` must be set only for a Rev 2 or later writer (the default, false, suits every revision): the time's nanoseconds then go exactly into Trace Header Extension 1, which a Rev 1 or Rev 0 writer has not got (it would refuse them). Without it the time goes in as seconds with a fraction, as far as the format and the writer keep one. `writeSegy` sets it from its options. Raises `VibWriteError` for a shot or an option that cannot be written (docs/limits.md lists them). `externalConverter` requires Rev 1 with `extHeader = false` and is refused before any traces are appended. Raises `IOError` when a write to the file fails.

### `writeSegdTraces`

```nim fragment
proc writeSegdTraces(w: var SeismicWriter; s: VibShot; opts = VibWriteOptions())
```

Appends the traces of `s` to the open SEG-D Rev 3 writer `w`, one record numbered by `opts.record` (records must not go backwards: sort shots by number). The time is kept to the microsecond, the resolution of SEG-D's timestamps. With `vendorLayout` the first trace of the record carries the shot block as the record's external header. The traces stand in the order written; the writer makes one channel set per channel type, in the order the types first appear, so a reader that goes by sets sees the traces grouped by type. Raises `VibWriteError` for a shot or an option that cannot be written (docs/limits.md lists them), also for `externalConverter`, and `IOError` when a write to the file fails.

### `withVibShotCard`

```nim fragment
func withVibShotCard(cards: seq[string]): seq[string]
```

`cards` as the first 36 cards (blank ones added, those beyond the 36th dropped) and card 37 `VibShotCardText`, which a SEG-Y file with shot stanzas must carry.

### `textCards`

```nim fragment
proc textCards(s: VibShot; opts: VibWriteOptions): seq[string]
```

The textual header cards of a SEG-Y file written from `s`: each at most 76 characters (parseSEG adds a card number), longer lines continued on the next card, at most 38 cards; with `vendorLayout` the first 36 and card 37 (`withVibShotCard`). Raises `VibWriteError` for options `writeSegy` would refuse.

### `addShotBlock`

```nim fragment
proc addShotBlock(w: var SeismicWriter; s: VibShot; opts = VibWriteOptions())
```

Adds the shot block of `s` to the open SEG-Y writer `w` as the stanza `parseSSVIB:Shot v1`. Call it for every shot to go into the file, before the first trace of any (parseSEG takes stanzas only then), and open the writer with a text header that holds card 37 (`withVibShotCard`, which `textCards` applies with `vendorLayout`). `writeSegy` does all of it for one shot. Raises `VibWriteError`, also for parseSEG's refusals (after the first trace, a SEG-D writer, Rev 0).

### `writeSegy`

```nim fragment
proc writeSegy(s: VibShot; path: string; opts = SegyOutputOptions();
               vib = VibWriteOptions())
```

Writes `s` as a SEG-Y file at `path`, replacing a file there: one record and the traces `vib` chooses (docs/guide/write-segy-segd.md). When `opts.text` is empty the textual header names the file, the time axis, the traces and the units. Raises `VibWriteError` for a shot or an option that cannot be written (docs/limits.md; an `externalConverter` shot needs a Rev 1 `opts.revision`), and `IOError` when the file cannot be written. Raises `VibDiagnosticsError` if the finished file has writer diagnostics. Can be called from a `{.thread.}` proc as it is. Threads may share the shot if none changes it.

### `writeSegd`

```nim fragment
proc writeSegd(s: VibShot; path: string; vib = VibWriteOptions())
```

Writes `s` as a SEG-D Rev 3 file at `path`, replacing a file there: one record, a channel set per channel type, 32-bit float samples. The recording time is the time of t = 0 when the trigger time is known and the shot has a trigger frame, else the second the recording began. No free text: only the shot block (`vendorLayout`) flags an incomplete recording. Raises `VibWriteError` for a shot or an option that cannot be written (docs/limits.md), and `IOError` when the file cannot be written. Raises `VibDiagnosticsError` if the finished file has writer diagnostics. Can be called from a `{.thread.}` proc as it is. Threads may share the shot if none changes it.

### `writeSegyTo`

```nim fragment
proc writeSegyTo(s: VibShot; folder: string; serial: int64;
                 opts = SegyOutputOptions(); vib = VibWriteOptions();
                 overwrite = false): string
```

`writeSegy` into `folder` (made when missing) under the name `vibFileStem(s, serial)` and `.sgy`; returns the path. The serial is the controller's: the file does not hold it, so the caller says it (and it goes into the text header). An existing file raises `VibWriteError` unless `overwrite`: an empty file claims the name in one step and stands there while the shot is written, so two writers after the same name cannot both succeed. Raises `VibWriteError` also for a negative serial and for what `writeSegy` refuses, and `IOError` when the folder or the file cannot be written. Raises `VibDiagnosticsError` if the finished file has writer diagnostics.

### `writeSegdTo`

```nim fragment
proc writeSegdTo(s: VibShot; folder: string; serial: int64;
                 vib = VibWriteOptions(); overwrite = false): string
```

`writeSegyTo`'s SEG-D twin: `writeSegd` into `folder` under `vibFileStem(s, serial)` and `.sgd`; returns the path. Raises `VibWriteError` for a file that exists (unless `overwrite`), a negative serial and what `writeSegd` refuses, and `IOError` when the folder or the file cannot be written. Raises `VibDiagnosticsError` if the finished file has writer diagnostics.

### `VibUnits`

```nim fragment
VibUnits = enum
  vuCounts,                 ## raw counts, as recorded (default)
  vuPhysical                 ## pounds-force, g and percent, by `scaleOf` (needs `VibWriteOptions.scale`)
```

The units of the samples written.

### `VibTraceOrder`

```nim fragment
VibTraceOrder = enum
  voFile,                   ## the channels in file order, then the per-cycle values, then the ground forces
  voForces ## by role: the reference; the primary set's reaction-mass acceleration, baseplate
           ## acceleration and ground force; the other set's the same three; torque motor,
           ## valve, mass displacement, drive; the per-cycle values. A trace that is not
           ## chosen is left out and the rest keep their order.
```

The order of the traces in the file.

### `VibTimeAxis`

```nim fragment
VibTimeAxis = enum
  vaTrigger, ## t = 0 at the trigger frame: sample 0 is at minus the trigger frame times the
              ## interval. Falls back to `vaRecord` for a shot without a trigger frame.
  vaRecord                   ## t = 0 at the first frame: all frames from the start of the record
```

Which instant of the record is t = 0.

### `VibWriteOptions`

```nim fragment
VibWriteOptions = object
  units*: VibUnits = vuCounts
  scale*: VibScale           ## the caller's constants for `vuPhysical` and `externalConverter`
  force*: bool = true        ## `vuPhysical`: accelerations as forces (lbf) rather than g
  channels*: set[VibChannel] = {vcReference..vcDrive}
  cycleValues*: bool = false ## add the two per-cycle float channels
  groundForce*: set[VibSet] = {vsB} ## The computed traces: baseplate weight times baseplate plus reaction-mass
                                    ## weight times reaction mass, of each set named. In pounds-force with
                                    ## `vuPhysical`, else in pound-counts.
  primary*: VibSet = vsB     ## the set that gets the standard codes 19, 18 and 20
  timeAxis*: VibTimeAxis = vaTrigger
  traceOrder*: VibTraceOrder = voFile ## The order of the traces in the file. Trace codes and samples follow their
                                      ## column; the SEG-Y trace number and the SEG-D channel number are both the
                                      ## position in the order written. `externalConverter` has its own order and
                                      ## ignores this.
  removeMean*: bool = false  ## subtract each written column's mean (before scaling)
  record*: int64 = -1        ## the record number: -1 is the file name's number, else 1
  controllerSerial*: int64 = -1 ## the controller's serial, for the text header; -1 none
  segdReference*: SegdChannelType = sctSourceRefSweep ## The SEG-D channel type of the reference: `sctSourceRefSweep` (0x96) or
                                                      ## `sctSourceRefPilot` (0x98).
  externalConverter*: bool = false ## Write the 13 traces of the external converter that some sites use, instead
                                   ## of the options above: the first `converterCut` frames dropped, every column's
                                   ## mean removed, its scales (`scale` has no built-in values: all four constants
                                   ## are the caller's) and its codes: 21 reference, 19 18 20 baseplate, mass and
                                   ## their sum of set A, 29 28 30 the same of set B, 33 torque motor, 34 valve, 35
                                   ## mass displacement, 36 drive, 1 and 1 the per-cycle values. The two sums are
                                   ## computed in pounds-force from the weights as the converter does. SEG-Y Rev 1
                                   ## only: codes 28 to 36 mean electromagnetic data in Rev 2.
  converterCut*: int = -1    ## frames the converter drops from the start (no built-in value)
  vendorLayout*: bool = true ## Write every value of the record that is not a sample into the file as a shot
                             ## block (`shotBlock`): in SEG-Y one binary stanza `parseSSVIB:Shot v1` in the
                             ## extended textual header, found by card 37; in SEG-D the record's external
                             ## header. False writes the plain file (the same traces). SEG-Y Rev 0 has no
                             ## stanzas: `writeSegy` refuses it with `vendorLayout`.
  datFileNumber*: int64 = -1 ## The file number of the `.dat` file of the same sweep, when the caller paired
                             ## them: written into the block and the text header as given, never looked up.
                             ## -1: not paired.
```

What the writers do with a shot.

### `segyTraceCode`

```nim fragment
func segyTraceCode(c: VibChannel; primary = vsB): int16
```

The SEG-Y trace code of channel `c`: 21 for the reference, 19 and 18 for the baseplate and reaction-mass accelerations of the `primary` set, 256 plus the column number for every other channel.

### `segyTraceCode`

```nim fragment
func segyTraceCode(v: VibCycleValue): int16
```

265 and 266: 256 plus the column number.

### `segyGroundForceCode`

```nim fragment
func segyGroundForceCode(which: VibSet; primary = vsB): int16
```

20 for the ground force of the `primary` set, 267 for the other's.

### `segdChannelType`

```nim fragment
func segdChannelType(c: VibChannel; primary = vsB; reference = sctSourceRefSweep): SegdChannelType
```

The SEG-D Rev 3 channel type: source reference sweep (0x96, or `reference`), base plate (0x95) and mass (0x99) of the `primary` set, valve (0x9B), excitation (0x9A) for the drive, other (0x97) for everything else.

### `toTraceKeys`

```nim fragment
func toTraceKeys(s: VibShot; code: int16; channel: int;
                 opts = VibWriteOptions(); firstFrame = 0; segyMajor = 1): TraceKeys
```

The keys of trace number `channel` (from 1) of `s` in parseSEG's shape: the record number, the trace `code`, its status for SEG-Y revision `segyMajor` (auxiliary for codes 18 to 22, unknown for the codes above 22, and in Rev 0 for every code but 1), the interval as `s` says, the time of sample `firstFrame` as `t0Ms`, in ms from the t = 0 that `opts.timeAxis` chooses, and as `time` the time of t = 0 when the trigger time is known and the shot has a trigger frame, else the second the recording began. No position, line or station.

## parseSSVIB/types

### `VibChannel`

```nim fragment
VibChannel = enum
  vcReference = "reference", vcBaseplateA = "baseplate acceleration, set A",
  vcMassA = "reaction-mass acceleration, set A",
  vcBaseplateB = "baseplate acceleration, set B",
  vcMassB = "reaction-mass acceleration, set B",
  vcTorqueMotor = "torque-motor current", vcValve = "valve displacement",
  vcMassStroke = "mass displacement", vcDrive = "drive output (probable)"
```

The nine 16-bit channels, in file order (frame columns 0 to 8). The names are what the channels are most probably; docs/guide/read-a-file.md tells what is known of each.

### `VibCycleValue`

```nim fragment
VibCycleValue = enum
  vvDriveRatio = "per-cycle value 1 (tracks drive / ground force)",
  vvCycle2 = "per-cycle value 2 (meaning unknown)"
```

The two float channels (frame columns 9 and 10), which the controller updates once per sweep cycle.

### `VibSet`

```nim fragment
VibSet = enum
  vsA = "A",                ## accelerometer set A: the set the controller's QC report follows (probable)
  vsB = "B"                  ## accelerometer set B: the set the `.dat` file records
```

The two accelerometer sets. Both sets are measurements of the vibrator's motion through two acquisition paths; which path runs through the controller's electronics is not known.

### `VibKind`

```nim fragment
VibKind = enum
  vkNotVib,                 ## not "VIB", or shorter than 4 bytes
  vkSignature,              ## byte 3 is 11: the record this library decodes
  vkOther                    ## "VIB" with another byte 3 (6 is known): a different file, not decoded
```

What the first four bytes say a file is (`vibKind`).

### `VibError`

```nim fragment
VibError {.acyclic.} = object of ValueError
```

A refusal of this library, in plain words.

### `VibFormatError`

```nim fragment
VibFormatError {.acyclic.} = object of VibError
  offset*: int64 = -1        ## byte offset of the problem in the file; -1 if none
```

Not a `.vib` signature record, or bytes that break the format. The message is plain words.

### `VibIncompleteError`

```nim fragment
VibIncompleteError {.acyclic.} = object of VibFormatError
```

A partial last frame (a copy cut short), a header cut short, or no frame at all.

### `VibWriteError`

```nim fragment
VibWriteError {.acyclic.} = object of VibError
```

A shot or an option that the SEG-Y or SEG-D writer cannot take.

### `VibTime`

```nim fragment
VibTime = object
  year*, month*, day*, hour*, minute*, second*: int
  nanosecond*: int
```

A time of day, UTC. `nanosecond` is 0 for the header's start time, which is stored to the second.

### `VibHeader`

```nim fragment
VibHeader = object
  channelsPerFrame*: int     ## byte 3: 11
  valveCal*, massCal*: float32 ## LVDT calibrations, bytes 4 to 11
  unknown12*, unknown16*: float32 ## bytes 12 to 19: meaning unknown
  holdDownLb*: float32       ## bytes 20 to 23: the hold-down weight, pounds
  sensitivity1*, sensitivity2*: float32 ## bytes 24 to 31: the accelerometer sensitivity, twice; which sensor each
                                        ## belongs to is unknown (equal in every file seen)
  baseplateLb*, massLb*: float32 ## bytes 32 to 39: the baseplate and reaction-mass weights
  raw*: array[47, byte]      ## the 47 header bytes
```

The header's numbers as stored: `float32`, not checked (NaN stays NaN).

### `VibSweep`

```nim fragment
VibSweep = object
  valid*: bool
  triggerFrame*: float64 = NaN ## fractional frame of the sweep's phase origin
  triggerSigmaFrames*: float64 = NaN ## The formal one-sigma uncertainty of `triggerFrame`, from the fit's residuals
                                                        ## (frames). It leaves out errors of the model itself (a sweep that is not
                                                        ## exactly linear).
  startHz*, rateHzPerS*: float64 = NaN
  residualCycles*: float64 = NaN ## the largest phase residual of any crossing
  rmsCycles*: float64 = NaN ## the rms of the phase residuals
  crossings*: int            ## zero crossings found in the reference
```

The linear-sweep fit of the reference (`fitSweep`). `valid` is false for a pulse, a non-linear sweep, a reference with fewer than 200 zero crossings or a residual above 0.05 cycles; the numbers are then NaN.

### `VibTriggerSource`

```nim fragment
VibTriggerSource = enum
  tsNone,                   ## no trigger frame
  tsEstimated,              ## from the reference (the sweep fit)
  tsGiven                    ## set by the caller (`setTriggerFrame` or `setTrigger`)
```

Where a shot's trigger frame comes from.

### `VibInfo`

```nim fragment
VibInfo = object of RootObj
  header*: VibHeader
  start*: VibTime            ## the second the recording began (not the trigger)
  frames*: int               ## whole frames present
  tailBytes*: int            ## bytes after the last whole frame (0 in every file seen)
  complete*: bool            ## `tailBytes` is 0
  incompleteWhy*: string     ## plain words when not `complete`
  sampleIntervalUs*: float64 = 500.0 ## The interval of the frames. The file does not state it: this is what the
                                     ## caller said (500 by default).
  nameNumber*: int64 = -1    ## the digits of a `NNNN.VIB` file name (path readers only)
```

Everything but the samples: what a file list shows (`readVibInfo`).

### `VibShot`

```nim fragment
VibShot = object of VibInfo
  data*: array[VibChannel, seq[int16]] ## equal lengths, raw counts as recorded
  cycle*: array[VibCycleValue, seq[float32]] ## as stored
  sweep*: VibSweep           ## the fit of the reference (invalid when not run)
  triggerFrame*: float64 = NaN ## The trigger as a fractional frame: the sweep fit's estimate
                                                  ## (`triggerSource` `tsEstimated`, its uncertainty in `triggerSigmaFrames`) or
                                                  ## the caller's (`tsGiven`); NaN for `tsNone`.
  triggerSigmaFrames*: float64 = NaN ## NaN when the caller gave the frame
  triggerSource*: VibTriggerSource
  trigger*: VibTime          ## UTC, valid only when `triggerKnown`
  triggerKnown*: bool        ## the caller gave the trigger time (from a `.dat`)
  endsInSweep*: bool         ## the record stops inside the sweep (a stopped recording)
```

One decoded `.vib` file: its `VibInfo` and the samples.

### `VibScale`

```nim fragment
VibScale = object
  accMvPerCount*: float64 = NaN ## `g = counts * this / sensitivity`
  torquePctPerCount*: float64 = NaN ## torque-motor current, percent per count
  lvdtFactor*: float64 = NaN ## valve and mass displacement: `% = counts * this / calibration`
  drivePerCount*: float64 = NaN ## the drive output, per count (its unit is unknown)
```

The per-count constants of the external converter. There are no built-in values: the caller says them. NaN means not given; a value that needs it raises `VibError`, and a writer raises `VibWriteError`.

### `VibHeaderBytes`

```nim fragment
VibHeaderBytes = 47
```

the size of a file's header

### `VibFrameBytes`

```nim fragment
VibFrameBytes = 26
```

the size of a frame: one sample of every channel

### `VibSignatureKind`

```nim fragment
VibSignatureKind = 11
```

the value of byte 3 of the records this library decodes

### `MaxVibBytes`

```nim fragment
MaxVibBytes = 67108864
```

larger files are refused before reading

### `<`

```nim fragment
func `<`(a, b: VibTime): bool
```

True when `a` is before `b`, to the nanosecond. Second 60 sorts after second 59 of the same minute and before second 0 of the next minute.

### `<=`

```nim fragment
func `<=`(a, b: VibTime): bool
```

True when `a` is before or equal to `b`, with the same ordering as `<`.

## parseSSVIB/units

### `scaleOf`

```nim fragment
func scaleOf(s: VibInfo; c: VibChannel; k: VibScale; force = true): float64
```

The factor that turns the counts of `c` into physical values, from the header of `s` and the constants `k`: docs/guide/read-a-file.md has the table of the units and the constant each channel needs. `force` chooses pounds-force over g for the accelerations. Raises `VibError` when a header value or a constant it needs is not finite and above 0.

### `physical`

```nim fragment
func physical(s: VibShot; c: VibChannel; k: VibScale; force = true): seq[float32]
```

Channel `c` in physical values: `float32(scaleOf(...) * count)`, the sign as recorded. Raises `VibError` as `scaleOf` does.

### `groundForce`

```nim fragment
func groundForce(s: VibShot; which = vsB; k = VibScale()): seq[float32]
```

The ground force of accelerometer set `which`, computed as the baseplate weight times the baseplate acceleration plus the reaction-mass weight times the reaction-mass acceleration, per frame, in `float64` and then `float32`. With `k.accMvPerCount` given the counts are scaled to pounds-force (an estimate, as good as the constant); without it the values are in pound-counts: the same shape, proportional to pounds-force. The sign is as recorded. Raises `VibError` for a weight, or a given constant or the sensitivity, that is not finite and above 0, and for two channels of different lengths (a shot that was not decoded).
