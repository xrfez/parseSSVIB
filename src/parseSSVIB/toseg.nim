## A decoded `.vib` shot as SEG-Y or SEG-D, through parseSEG's writers.
##
## `toTraceKeys` and `VibShot.samples` give the shape parseSEG's `writeTrace` takes;
## `writeSegyTraces` and `writeSegdTraces` hand every trace of a shot to an open
## writer, so several shots can go into one file, a record each. The `.vib` holds raw
## counts: the options of `VibWriteOptions` decide any scaling, mean removal and
## derived trace. Samples are written exactly as recorded and no option changes a
## sign.
##
## **Traces**, in `traceOrder` (default `voFile`): the chosen channels in file order,
## then the two per-cycle values (when asked), then the computed ground forces; or
## `voForces`, the roles in the `.dat` file's order (see `VibTraceOrder`). The set that
## `primary` names (B by default: the one the `.dat` file records) gets the standard
## codes; every other column gets 256 plus its column number, a code that is "optional
## use" in Rev 1 and Rev 2 alike.
##
## | trace | SEG-Y code | SEG-D type |
## |---|---:|---|
## | reference | 21 | `segdReference` (0x96, or 0x98) |
## | baseplate acceleration of the primary set | 19 | 0x95 |
## | reaction-mass acceleration of the primary set | 18 | 0x99 |
## | ground force of the primary set, computed | 20 | 0x93 |
## | torque-motor current, valve, mass displacement, drive, other set's accelerations, per-cycle values | 256 + column | 0x97, valve 0x9B, drive 0x9A |
## | ground force of the other set, computed | 267 | 0x97 |
##
## **Time.** With `vaTrigger` (the default) the time of sample 0 is minus the trigger
## frame times the interval (negative: the pre-trigger), so t = 0 is the trigger, when
## the shot has a trigger frame (the estimate of the sweep fit, or the caller's);
## otherwise, and with `vaRecord`, t = 0 is the first frame. SEG-Y keeps the fraction
## of a millisecond. The `time` key is the time of t = 0 only when the caller gave the trigger time
## (`setTrigger`) and the shot has a trigger frame: the trigger time, or with `vaRecord` the trigger
## time minus the trigger frame times the interval. In every other case, a trigger time without a
## frame among them, it is the second the recording began, the time of no sample; the text header
## says which. The `.vib` has no position, line or station: none is written.
##
## **The shot block.** With `vendorLayout` (the default) every value of the record that
## is not a sample goes into the file too, as a 1280-byte block (`shotBlock`): in SEG-Y
## the binary stanza `parseSSVIB:Shot v1` of the extended textual header (card 37
## says so: `VibShotCardText`), in SEG-D the record's external header. It holds the
## decoded values (frame count, trigger and sweep fit, the headers' date and time), what the
## caller supplied (record, controller serial, paired `.dat` file number, trigger
## time), the options, a table of the traces written with the factor and mean that
## turn the counts into the samples, and the file's 47 header bytes verbatim. The vendor
## maps in `vendormaps/` decode it by field name through parseSEG. The traces are the
## same with the layout on or off; SEG-Y Rev 0 has no stanzas, so `writeSegy` refuses
## it with the layout. The block is big-endian, the header inside it the file's own
## bytes; polarity is as recorded. `addShotBlock` and `withVibShotCard` serve a writer
## of many shots.
##
## `writeSegy`, `writeSegd`, `writeSegyTo` and `writeSegdTo` can be called from a
## `{.thread.}` proc as they are. Several threads may read one `VibShot` at a time,
## as long as none changes it. Who opens a parseSEG writer in a thread to put many
## shots in one file wraps `openSeismicWriter` and `close` in `{.cast(gcsafe).}:`,
## until parseSEG marks them; the appending procs of this library need nothing.
## Independent writes use distinct paths.
##
## **Errors.** A value the format cannot hold or an option that makes no sense raises
## `VibWriteError` with plain words: a constant a physical trace needs and the caller
## did not give, a record number SEG-D cannot hold, an interval that is not a whole
## number of microseconds for SEG-D, an existing file in the folder forms. Whatever
## else parseSEG refuses for a shot is translated into the same error. Problems with
## the file system raise `IOError`. Writer diagnostics for a finished file raise
## `VibDiagnosticsError`, a child of `IOError`.

import std/[math, os, strutils]
when defined(windows):
  import std/winlean
else:
  import std/posix
import parseSEG
import ./[decode, shotblock, traceplan, types, units]

# Name by name: the rest of `traceplan` and `shotblock` is for this module only.
export
  VibUnits, VibTraceOrder, VibTimeAxis, VibWriteOptions, segyTraceCode,
  segyGroundForceCode, segdChannelType, toTraceKeys, VibShotBlockBytes, VibShotMagic

const
  PackageVersion = "0.1.3"
  CardWidth = 76 ## parseSEG puts "C nn " before each textual header card of 80
  MaxSegdFileNumber = 16_777_215
  MaxSegyRecord = 2_147_483_647 ## the field is 32 bits
  MaxIntervalUs = 65535.0 ## the SEG-Y sample interval field is 16 bits
  RecognitionCard = 37 ## the textual header card that names the shot stanza
  MaxTextCards = 38

const VibShotCardText* = "PARSESSVIB SHOT STANZAS VERSION 1 (MAP PARSESSVIB-SEGY-1)"
  ## Card 37 of a SEG-Y file written with `vendorLayout`: what the vendor map
  ## `parseSSVIB-segy-1` recognises the file by.

type VibDiagnosticsError* = object of IOError
  ## parseSEG reported diagnostics after finishing the file. Keep the file and
  ## review the diagnostics in the message.

func positive(v: float64): bool =
  v > 0 and v < Inf

proc checkScale(s: VibShot, opts: VibWriteOptions) =
  ## Refuses a shot that lacks a constant or a weight the chosen units need. It tries
  ## every `scaleOf` that `factorsOf` (traceplan.nim) will call, so that a missing
  ## constant raises a `VibWriteError` with context before writing starts.

  # Here and below, an error that takes the place of another is raised after the `except`.
  # Any ref to the first error or a call of `fail` in the `except` would leave ORC's
  # cycle buffer behind when the thread ends.
  var failure = ""
  if opts.externalConverter or opts.units == vuPhysical:
    try:
      for c in VibChannel:
        if opts.externalConverter or c in opts.channels:
          discard scaleOf(s, c, opts.scale, opts.force or opts.externalConverter)
    except VibError:
      failure =
        getCurrentExceptionMsg() & " (needed for " & (
          if opts.externalConverter:
            "the external converter's traces"
          else: "physical units"
        ) & ")"
    if failure.len > 0:
      fail(s, failure)
  if opts.units == vuCounts and not opts.externalConverter:
    for which in opts.groundForce:
      let (wb, wm) = (float64(s.header.baseplateLb), float64(s.header.massLb))
      if not positive(wb) or not positive(wm):
        fail(
          s,
          "the header's weights are " & $wb & " and " & $wm & " lb: the " &
            "ground force of set " & $which &
            " cannot be computed (set groundForce = {} to " & "write without it)",
        )
  if opts.units == vuPhysical and not opts.externalConverter and opts.groundForce != {}:
    try:
      for which in opts.groundForce:
        discard scaleOf(
          s, (if which == vsA: vcBaseplateA else: vcBaseplateB), opts.scale, true
        )
        discard scaleOf(s, (if which == vsA: vcMassA else: vcMassB), opts.scale, true)
    except VibError:
      failure =
        getCurrentExceptionMsg() &
        " (needed for the ground force in pounds-force; set groundForce = {} to write without it)"
    if failure.len > 0:
      fail(s, failure)

proc checkOptions(s: VibShot, opts: VibWriteOptions, segd: bool, major = 1) =
  ## Everything that makes a shot or the options unwritable, said in our words.
  if s.len == 0:
    fail(s, "the shot holds no samples")
  for c in VibChannel:
    if s.data[c].len != s.len:
      fail(
        s,
        "the " & $c & " channel has " & $s.data[c].len & " samples, the " & "reference " &
          $s.len,
      )
  for v in VibCycleValue:
    if s.cycle[v].len != s.len:
      fail(
        s, "the " & $v & " has " & $s.cycle[v].len & " samples, the reference " & $s.len
      )
  if not (s.sampleIntervalUs > 0 and s.sampleIntervalUs < Inf):
    fail(s, "the sample interval " & $s.sampleIntervalUs & " us is not positive")
  if opts.record < -1:
    fail(s, "the record number " & $opts.record & " is negative")
  if opts.datFileNumber < -1:
    fail(s, "the paired .dat file number " & $opts.datFileNumber & " is negative")
  if s.hasTrigger and not (s.triggerFrame >= 0 and s.triggerFrame <= float64(s.len)):
    fail(
      s,
      "the trigger frame " & $s.triggerFrame & " is outside the shot's " & $s.len &
        " frames",
    )
  if not s.triggerSigmaFrames.isNaN and
      not (s.triggerSigmaFrames >= 0 and s.triggerSigmaFrames <= 1e6):
    fail(
      s,
      "the trigger frame's uncertainty " & $s.triggerSigmaFrames &
        " is not between 0 and 1e6 frames",
    )
  if s.sampleIntervalUs > MaxIntervalUs:
    fail(
      s,
      "the sample interval " & $s.sampleIntervalUs & " us is above " & $MaxIntervalUs &
        ", the most a SEG-Y interval field holds",
    )
  if not segd and recordOf(s, opts) > MaxSegyRecord:
    fail(
      s,
      "the record number " & $recordOf(s, opts) & " is above " & $MaxSegyRecord &
        ", the most a SEG-Y field record number holds",
    )
  if opts.externalConverter:
    if segd:
      fail(
        s,
        "the external converter's traces are SEG-Y Rev 1 only: its trace " &
          "codes mean something else in SEG-D",
      )
    if major >= 2:
      fail(
        s,
        "the external converter's traces are SEG-Y Rev 1 only: its trace " &
          "codes 28 to 36 mean electric and magnetic field components in Rev 2",
      )
    if major == 0:
      fail(s, "the external converter's traces are SEG-Y Rev 1 only, not Rev 0")
    if opts.converterCut < 0 or opts.converterCut >= s.len:
      fail(
        s,
        "the converter's cut of " & $opts.converterCut & " frames is not " &
          "between 0 and the shot's " & $(s.len - 1) & " frames",
      )
  checkScale(s, opts)
  if plan(s, opts, segd).len == 0:
    fail(s, "no trace is chosen: channels, cycle values and ground forces are empty")
  if segd:
    if opts.segdReference notin {sctSourceRefSweep, sctSourceRefPilot}:
      fail(
        s,
        "the SEG-D reference channel type is 0x" & toHex(ord(opts.segdReference), 2) &
          ", not 0x96 or 0x98",
      )
    if s.sampleIntervalUs != floor(s.sampleIntervalUs):
      fail(
        s,
        "the sample interval " & $s.sampleIntervalUs &
          " us is not a whole number of microseconds, which SEG-D needs",
      )
    if recordOf(s, opts) > MaxSegdFileNumber:
      fail(
        s,
        "the record number " & $recordOf(s, opts) & " is above " & $MaxSegdFileNumber &
          ", the most SEG-D can number",
      )
  if opts.vendorLayout:
    checkBlockFields(s, opts)

proc shotBlock*(s: VibShot, opts: VibWriteOptions): seq[byte] =
  ## The 1280-byte shot block of `s` written with `opts`: every value of the record that
  ## is not a sample (the decoded frame count, trigger and sweep fit, the caller's record
  ## number, serial and `.dat` file number, the options), a table of the traces written
  ## (what each is, its codes, unit, factor and mean) and the file's 47 header bytes,
  ## verbatim. Big-endian, laid out as the vendor maps in `vendormaps/` say (byte 1
  ## `VibShotMagic`, layout version 1, block length 1280). An integer that is not known
  ## is 0xFFFFFFFF, a float NaN, the trigger time zeros (with `triggerKnown` 0); unused
  ## bytes are 0, and the 76 of `incompleteWhy` are blanks after the words, cut at the
  ## last space. The samples are not in it, and no sign is changed anywhere. Raises
  ## `VibWriteError` for options `writeSegy` refuses or a value the block cannot hold.
  checkOptions(s, opts, false)
  checkBlockFields(s, opts)
  buildBlock(s, opts)

template translating(s: VibInfo, what: string, body: untyped) =
  var failure = ""
  try:
    body
  except IOError:
    raise
  except VibWriteError:
    raise
  except CatchableError:
    failure = "cannot be written as " & what & ": " & getCurrentExceptionMsg()
  if failure.len > 0:
    fail(s, failure)

template callWriter(call: untyped) =
  # Each writer owns its sink and buffers. The cast stays until parseSEG's base
  # method `close`, and the forward declaration of `checkRecordingTime`
  # (model/writefile.nim), are gcsafe.
  {.cast(gcsafe).}:
    call

proc writeSegyTraces*(
    w: var SeismicWriter,
    s: VibShot,
    opts = VibWriteOptions(),
    extHeader = false,
    major = 1,
) =
  ## Appends the traces of `s` to the open SEG-Y writer `w`: one record. `major` is the
  ## writer's SEG-Y revision (0, 1 or 2; `extHeader` means 2): Rev 0 knows trace codes 1
  ## to 8 only, and the traces' status is set so that parseSEG still keeps the codes.
  ## `extHeader` must be set only for a Rev 2 or later writer (the default, false, suits
  ## every revision): the time's nanoseconds then go exactly into Trace Header Extension 1,
  ## which a Rev 1 or Rev 0 writer has not got (it would refuse them). Without it the
  ## time goes in as seconds with a fraction, as far as the format and the writer
  ## keep one. `writeSegy` sets it from its options. Raises `VibWriteError` for a shot or
  ## an option that cannot be written (docs/limits.md lists them). `externalConverter`
  ## requires Rev 1 with `extHeader = false` and is refused before any traces are appended.
  ## Raises `IOError` when a write to the file fails.
  let rev =
    if extHeader:
      max(major, 2)
    else:
      major
  checkOptions(s, opts, false, rev)
  var overrides: seq[HeaderOverride] = @[]
  if extHeader:
    overrides.add headerOverride("ext1.nanoseconds", headerClock(s, opts).nanosecond)
  for t in outTraces(s, opts, false, extHeader, rev):
    translating(s, "SEG-Y"):
      callWriter:
        w.writeTrace(t.keys, t.samples, overrides, t.channelType)

proc writeSegdTraces*(w: var SeismicWriter, s: VibShot, opts = VibWriteOptions()) =
  ## Appends the traces of `s` to the open SEG-D Rev 3 writer `w`, one record numbered
  ## by `opts.record` (records must not go backwards: sort shots by number). The time
  ## is kept to the microsecond, the resolution of SEG-D's timestamps. With
  ## `vendorLayout` the first trace of the record carries the shot block as the
  ## record's external header. The traces stand in the order written; the writer makes
  ## one channel set per channel type, in the order the types first appear, so a reader
  ## that goes by sets sees the traces grouped by type. Raises
  ## `VibWriteError` for a shot or an option that cannot be written (docs/limits.md lists
  ## them), also for `externalConverter`, and `IOError` when a write to the file fails.
  checkOptions(s, opts, true)
  var block0: seq[byte] = @[]
  if opts.vendorLayout:
    block0 = buildBlock(s, opts)
  var first = true
  for t in outTraces(s, opts, true, false):
    translating(s, "SEG-D"):
      let externalHeader =
        if first:
          block0
        else:
          @[]
      callWriter:
        w.writeTrace(
          t.keys, t.samples, [], t.channelType, externalHeader = externalHeader
        )
    first = false

func wrapped(cards: var seq[string], text: string) =
  ## Adds `text` as cards of at most `CardWidth` characters, broken at spaces.
  var rest = text
  while rest.len > CardWidth:
    var at = rest.rfind(' ', 0, CardWidth)
    if at <= 2:
      at = CardWidth # no space, or only the continuation's own
    cards.add rest[0 ..< at]
    rest = "  " & rest[at .. ^1].strip(trailing = false)
  cards.add rest

func withVibShotCard*(cards: seq[string]): seq[string] =
  ## `cards` as the first 36 cards (blank ones added, those beyond the 36th dropped)
  ## and card 37 `VibShotCardText`, which a SEG-Y file with shot stanzas must carry.
  result = cards
  if result.len > RecognitionCard - 1:
    result.setLen(RecognitionCard - 1)
  while result.len < RecognitionCard - 1:
    result.add ""
  result.add VibShotCardText

proc textCards*(s: VibShot, opts: VibWriteOptions): seq[string] =
  ## The textual header cards of a SEG-Y file written from `s`: each at most 76
  ## characters (parseSEG adds a card number), longer lines continued on the next
  ## card, at most 38 cards; with `vendorLayout` the first 36 and card 37
  ## (`withVibShotCard`). Raises `VibWriteError` for options `writeSegy` would refuse.
  checkOptions(s, opts, false)
  var cards: seq[string] = @[]
  cards.wrapped "vibrator controller .vib signature record"
  if opts.controllerSerial >= 0:
    cards.wrapped "controller serial " & $opts.controllerSerial &
      " (given by the caller, not in the file)"
  if opts.datFileNumber >= 0:
    cards.wrapped "paired with .dat file number " & $opts.datFileNumber &
      " (given by the caller)"
  cards.wrapped "recording began " & $s.start & " (to the second), record " &
    $recordOf(s, opts) & ", sample interval " & $s.sampleIntervalUs & " us (assumed)"
  let axisTrigger = opts.timeAxis == vaTrigger and s.hasTrigger
  case s.triggerSource
  of tsNone:
    cards.wrapped "no trigger frame: t = 0 is the first frame"
  of tsEstimated:
    cards.wrapped "trigger frame " & formatFloat(s.triggerFrame, ffDecimal, 3) &
      " estimated from the reference (sweep fit, one sigma " &
      formatFloat(s.triggerSigmaFrames, ffDecimal, 3) & " frames)"
  of tsGiven:
    cards.wrapped "trigger frame " & formatFloat(s.triggerFrame, ffDecimal, 3) &
      " given by the caller"
  cards.wrapped (
    if axisTrigger: "t = 0 is the trigger: sample 0 is before it"
    else:
      "t = 0 is the first frame"
  )
  if s.triggerKnown and s.hasTrigger:
    cards.wrapped "date/time is the trigger time" &
      (if axisTrigger: "" else: " minus the trigger frame") &
      ", given by the caller (from the .dat file)"
  else:
    cards.wrapped "date/time is the second the recording began, not the trigger"
  var number = 0
  for p in plan(s, opts, false):
    inc number
    cards.wrapped "trace " & $number & " " & p.name & " (" & $unitOf(p, opts) & ")"
  if opts.externalConverter:
    cards.wrapped "converter-compatible traces: first " & $opts.converterCut &
      " frames dropped, mean removed"
    let k = opts.scale
    cards.wrapped "constants: acc " & $k.accMvPerCount & ", torque motor " &
      $k.torquePctPerCount & ", lvdt " & $k.lvdtFactor & ", drive " & $k.drivePerCount
  elif opts.units == vuPhysical:
    let k = opts.scale
    cards.wrapped "physical units; constants: acc " & $k.accMvPerCount &
      ", torque motor " & $k.torquePctPerCount & ", lvdt " & $k.lvdtFactor & ", drive " &
      $k.drivePerCount
    if opts.removeMean:
      cards.wrapped "mean removed"
  else:
    cards.wrapped (if opts.removeMean: "raw counts, mean removed" else: "raw counts")
  if opts.groundForce != {} or opts.externalConverter:
    cards.wrapped "ground force (computed, an estimate): baseplate weight x baseplate " &
      "acceleration + reaction-mass weight x reaction-mass acceleration"
  cards.wrapped "samples and signs as recorded: no polarity is changed"
  if not s.complete:
    cards.wrapped "incomplete recording: " & s.incompleteWhy
  if s.endsInSweep:
    cards.wrapped "the record ends inside the sweep: a stopped recording"
  cards.wrapped "written by parseSSVIB " & PackageVersion
  if cards.len > MaxTextCards:
    cards.setLen(MaxTextCards)
  if opts.vendorLayout:
    cards = withVibShotCard(cards)
  cards

proc finish(w: var SeismicWriter) =
  ## Closes the writer; raises `VibDiagnosticsError` if it reports diagnostics.
  var diagnostics: DiagLog
  callWriter:
    diagnostics = w.close()
  var problems: seq[string] = @[]
  for d in diagnostics:
    problems.add d.msg
  if problems.len > 0:
    raise newException(VibDiagnosticsError, problems.join("; "))

proc addShotBlock*(w: var SeismicWriter, s: VibShot, opts = VibWriteOptions()) =
  ## Adds the shot block of `s` to the open SEG-Y writer `w` as the stanza
  ## `parseSSVIB:Shot v1`. Call it for every shot to go into the file, before the first
  ## trace of any (parseSEG takes stanzas only then), and open the writer with a text
  ## header that holds card 37 (`withVibShotCard`, which `textCards` applies with
  ## `vendorLayout`). `writeSegy` does all of it for one shot. Raises `VibWriteError`,
  ## also for parseSEG's refusals (after the first trace, a SEG-D writer, Rev 0).
  let block0 = shotBlock(s, opts)
  translating(s, "SEG-Y"):
    w.addStanza("parseSSVIB", "Shot v1", block0)

proc checkSegyFile(s: VibShot, opts: SegyOutputOptions, vib: VibWriteOptions) =
  ## What a SEG-Y file must pass before a folder or a file is made: the options, and
  ## the vendor layout's refusal of Rev 0 (no extended textual header). Not for a
  ## caller's own writer: `writeSegyTraces` and `textCards` keep `checkOptions`.
  checkOptions(s, vib, false, int(opts.revision.major))
  if vib.vendorLayout and opts.revision.major < 1:
    fail(
      s,
      "the vendor layout needs SEG-Y Rev 1 or later (Rev 0 has no extended " &
        "textual header): choose a later revision or set vendorLayout to false",
    )

proc writeSegy*(
    s: VibShot, path: string, opts = SegyOutputOptions(), vib = VibWriteOptions()
) =
  ## Writes `s` as a SEG-Y file at `path`, replacing a file there: one record and the
  ## traces `vib` chooses (docs/guide/write-segy-segd.md). When `opts.text` is empty the
  ## textual header names the file, the time axis, the traces and the units. Raises
  ## `VibWriteError` for a shot or an option that cannot be written (docs/limits.md; an
  ## `externalConverter` shot needs a Rev 1 `opts.revision`), and `IOError` when the file
  ## cannot be written. Raises `VibDiagnosticsError` if the finished file has
  ## writer diagnostics.
  ## Can be called from a `{.thread.}` proc as it is. Threads may share the shot if none changes it.
  checkSegyFile(s, opts, vib)
  var o = opts
  if o.text.len == 0:
    o.text = textCards(s, vib)
  elif vib.vendorLayout:
    o.text = withVibShotCard(o.text)
  var w: SeismicWriter
  translating(s, "SEG-Y"):
    callWriter:
      w = openSeismicWriter(path, o)
  if vib.vendorLayout:
    w.addShotBlock(s, vib)
  w.writeSegyTraces(s, vib, opts.revision.major >= 2, int(opts.revision.major))
  translating(s, "SEG-Y"):
    w.finish()

proc writeSegd*(s: VibShot, path: string, vib = VibWriteOptions()) =
  ## Writes `s` as a SEG-D Rev 3 file at `path`, replacing a file there: one record,
  ## a channel set per channel type, 32-bit float samples. The recording time is the time
  ## of t = 0 when the trigger time is known and the shot has a trigger frame, else the
  ## second the recording began. No free text: only the shot block (`vendorLayout`) flags an
  ## incomplete recording. Raises `VibWriteError` for a shot or an option that cannot be
  ## written (docs/limits.md), and `IOError` when the file cannot be written.
  ## Raises `VibDiagnosticsError` if the finished file has writer diagnostics.
  ## Can be called from a `{.thread.}` proc as it is. Threads may share the shot if none changes it.
  checkOptions(s, vib, true)
  var w: SeismicWriter
  translating(s, "SEG-D"):
    let clock = headerClock(s, vib)
    let opts = SegdOutputOptions(
      sampleIntervalUs: s.sampleIntervalUs,
      numSamples: s.len,
      time: float64(clock.seconds) + float64(clock.nanosecond) / 1e9,
    )
    callWriter:
      w = openSeismicWriter(path, opts)
  w.writeSegdTraces(s, vib)
  translating(s, "SEG-D"):
    w.finish()

proc createExclusively(path: string): bool =
  ## Creates an empty file at `path` unless a file is there, in one step the file
  ## system makes atomic (`O_EXCL`, `CREATE_NEW`): false when `path` exists. Raises
  ## `OSError` for any other failure.
  when defined(windows):
    const alreadyExists = [80'i32, 183] # ERROR_FILE_EXISTS, ERROR_ALREADY_EXISTS
    let h = createFileW(
      newWideCString(path), GENERIC_WRITE, 0, nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0
    )
    result = h != INVALID_HANDLE_VALUE
    if result:
      discard closeHandle(h)
    elif getLastError() notin alreadyExists:
      raiseOSError(osLastError())
  else:
    let fd = posix.open(path.cstring, O_CREAT or O_EXCL or O_WRONLY, Mode(0o644))
    result = fd >= 0
    if result:
      discard posix.close(fd)
    elif errno != EEXIST:
      raiseOSError(osLastError())

proc claimedPath(
    s: VibShot, serial: int64, folder, ext: string, overwrite: bool
): string =
  ## The output path `folder / vibFileStem(s, serial) & ext`, with the folder made.
  ## Unless `overwrite`, the path is claimed by creating an empty file there,
  ## exclusively: of several writers after one name exactly one gets it, the others
  ## `VibWriteError`. (The winner's finished file replaces the empty one.)
  if serial < 0:
    fail(
      s,
      "the controller serial is " & $serial & ": the file name needs it (the " &
        "file does not hold it)",
    )
  result = folder / (vibFileStem(s, serial) & ext)
  var failure = ""
  try:
    createDir(folder)
    if not overwrite and not createExclusively(result):
      fail(s, "the output file " & result & " exists and is not overwritten")
  except OSError:
    failure = "cannot create " & result & ": " & getCurrentExceptionMsg().splitLines[0]
  if failure.len > 0:
    raise newException(IOError, failure)

template writeClaimed(path: string, overwrite: bool, body: untyped) =
  ## Runs `body`, which writes `path`; a failure removes the empty file claimed for it.
  try:
    body
  except VibDiagnosticsError:
    raise # the finished file stands: only a failed write leaves nothing behind
  except CatchableError:
    if not overwrite:
      discard tryRemoveFile(path) # the first failure is the one to report
    raise

proc writeSegyTo*(
    s: VibShot,
    folder: string,
    serial: int64,
    opts = SegyOutputOptions(),
    vib = VibWriteOptions(),
    overwrite = false,
): string =
  ## `writeSegy` into `folder` (made when missing) under the name
  ## `vibFileStem(s, serial)` and `.sgy`; returns the path. The serial is the
  ## controller's: the file does not hold it, so the caller says it (and it goes into
  ## the text header). An existing file raises `VibWriteError` unless `overwrite`: an
  ## empty file claims the name in one step and stands there while the shot is written,
  ## so two writers after the same name cannot both succeed. Raises `VibWriteError` also
  ## for a negative serial and for what `writeSegy` refuses, and `IOError` when the folder
  ## or the file cannot be written. Raises `VibDiagnosticsError` if the finished file
  ## has writer diagnostics.
  var v = vib
  v.controllerSerial = serial
  checkSegyFile(s, opts, v)
  result = claimedPath(s, serial, folder, ".sgy", overwrite)
  writeClaimed(result, overwrite):
    s.writeSegy(result, opts, v)

proc writeSegdTo*(
    s: VibShot,
    folder: string,
    serial: int64,
    vib = VibWriteOptions(),
    overwrite = false,
): string =
  ## `writeSegyTo`'s SEG-D twin: `writeSegd` into `folder` under
  ## `vibFileStem(s, serial)` and `.sgd`; returns the path. Raises `VibWriteError` for a
  ## file that exists (unless `overwrite`), a negative serial and what `writeSegd` refuses,
  ## and `IOError` when the folder or the file cannot be written.
  ## Raises `VibDiagnosticsError` if the finished file has writer diagnostics.
  var v = vib
  v.controllerSerial = serial
  checkOptions(s, v, true)
  result = claimedPath(s, serial, folder, ".sgd", overwrite)
  writeClaimed(result, overwrite):
    s.writeSegd(result, v)
