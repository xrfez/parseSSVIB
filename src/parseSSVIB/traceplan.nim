## The choice and the scaling of the traces: a part of `parseSSVIB/toseg`, for its use
## only. Callers import `parseSSVIB`, which has the public names of this module (the
## options `VibWriteOptions`, the trace codes and `toTraceKeys`); the rest may change
## with any version.
##
## `plan` lists the traces that the options choose, in order and with their codes;
## `factorsOf` and `unitOf` say how the counts of one become its samples; `outTraces`
## makes the samples and the keys. Nothing here opens a file or changes a sign.

import std/math
import parseSEG
import ./[decode, types, units]

const
  CodeReference = 21'i16
  CodeBaseplate = 19'i16
  CodeMass = 18'i16
  CodeGroundForce = 20'i16 ## the primary set's computed ground force
  CodeOtherBase = 256'i16 ## 256 + the column number for the other columns
  CodeGroundForceOther = 267'i16
  ConverterCodes = [21'i16, 19, 18, 20, 29, 28, 30, 33, 34, 35, 36, 1, 1]

type
  VibUnits* = enum ## The units of the samples written.
    vuCounts ## raw counts, as recorded (default)
    vuPhysical
      ## pounds-force, g and percent, by `scaleOf` (needs `VibWriteOptions.scale`)

  VibTraceOrder* = enum ## The order of the traces in the file.
    voFile
      ## the channels in file order, then the per-cycle values, then the ground forces
    voForces
      ## by role: the reference; the primary set's reaction-mass acceleration, baseplate
      ## acceleration and ground force; the other set's the same three; torque motor,
      ## valve, mass displacement, drive; the per-cycle values. A trace that is not
      ## chosen is left out and the rest keep their order.

  VibTimeAxis* = enum ## Which instant of the record is t = 0.
    vaTrigger
      ## t = 0 at the trigger frame: sample 0 is at minus the trigger frame times the
      ## interval. Falls back to `vaRecord` for a shot without a trigger frame.
    vaRecord ## t = 0 at the first frame: all frames from the start of the record

  VibWriteOptions* = object ## What the writers do with a shot.
    units*: VibUnits = vuCounts
    scale*: VibScale ## the caller's constants for `vuPhysical` and `externalConverter`
    force*: bool = true ## `vuPhysical`: accelerations as forces (lbf) rather than g
    channels*: set[VibChannel] = {low(VibChannel) .. high(VibChannel)}
    cycleValues*: bool = false ## add the two per-cycle float channels
    groundForce*: set[VibSet] = {vsB}
      ## The computed traces: baseplate weight times baseplate plus reaction-mass
      ## weight times reaction mass, of each set named. In pounds-force with
      ## `vuPhysical`, else in pound-counts.
    primary*: VibSet = vsB ## the set that gets the standard codes 19, 18 and 20
    timeAxis*: VibTimeAxis = vaTrigger
    traceOrder*: VibTraceOrder = voFile
      ## The order of the traces in the file. Trace codes and samples follow their
      ## column; the SEG-Y trace number and the SEG-D channel number are both the
      ## position in the order written. `externalConverter` has its own order and
      ## ignores this.
    removeMean*: bool = false ## subtract each written column's mean (before scaling)
    record*: int64 = -1 ## the record number: -1 is the file name's number, else 1
    controllerSerial*: int64 = -1
      ## the controller's serial, for the text header; -1 none
    segdReference*: SegdChannelType = sctSourceRefSweep
      ## The SEG-D channel type of the reference: `sctSourceRefSweep` (0x96) or
      ## `sctSourceRefPilot` (0x98).
    externalConverter*: bool = false
      ## Write the 13 traces of the external converter that some sites use, instead
      ## of the options above: the first `converterCut` frames dropped, every column's
      ## mean removed, its scales (`scale` has no built-in values: all four constants
      ## are the caller's) and its codes: 21 reference, 19 18 20 baseplate, mass and
      ## their sum of set A, 29 28 30 the same of set B, 33 torque motor, 34 valve, 35
      ## mass displacement, 36 drive, 1 and 1 the per-cycle values. The two sums are
      ## computed in pounds-force from the weights as the converter does. SEG-Y Rev 1
      ## only: codes 28 to 36 mean electromagnetic data in Rev 2.
    converterCut*: int = -1
      ## frames the converter drops from the start (no built-in value)
    vendorLayout*: bool = true
      ## Write every value of the record that is not a sample into the file as a shot
      ## block (`shotBlock`): in SEG-Y one binary stanza `parseSSVIB:Shot v1` in the
      ## extended textual header, found by card 37; in SEG-D the record's external
      ## header. False writes the plain file (the same traces). SEG-Y Rev 0 has no
      ## stanzas: `writeSegy` refuses it with `vendorLayout`.
    datFileNumber*: int64 = -1
      ## The file number of the `.dat` file of the same sweep, when the caller paired
      ## them: written into the block and the text header as given, never looked up.
      ## -1: not paired.

  TraceKind* = enum ## Where the samples of a trace come from.
    tkChannel ## one of the 16-bit channels
    tkCycle ## one of the per-cycle values
    tkGround ## computed: the ground force of a set

  TracePlan* = object ## One trace to write: what it holds and its codes.
    kind*: TraceKind ## where its samples come from
    channel*: VibChannel ## for `tkChannel`
    cycle*: VibCycleValue ## for `tkCycle`
    which*: VibSet ## for `tkGround`
    code*: int16 ## the SEG-Y trace code
    segd*: SegdChannelType ## the SEG-D channel type
    name*: string ## what the text header calls it

  OutTrace* = object ## One trace as parseSEG's writer takes it.
    keys*: TraceKeys ## its header values, by `toTraceKeys`
    samples*: seq[float32] ## scaled, from the first frame written on
    channelType*: SegdChannelType ## for SEG-D

func segyTraceCode*(c: VibChannel, primary = vsB): int16 =
  ## The SEG-Y trace code of channel `c`: 21 for the reference, 19 and 18 for the
  ## baseplate and reaction-mass accelerations of the `primary` set, 256 plus the
  ## column number for every other channel.
  case c
  of vcReference:
    CodeReference
  of vcBaseplateA:
    (if primary == vsA: CodeBaseplate else: CodeOtherBase + 1)
  of vcMassA:
    (if primary == vsA: CodeMass else: CodeOtherBase + 2)
  of vcBaseplateB:
    (if primary == vsB: CodeBaseplate else: CodeOtherBase + 3)
  of vcMassB:
    (if primary == vsB: CodeMass else: CodeOtherBase + 4)
  else:
    CodeOtherBase + int16(ord(c))

func segyTraceCode*(v: VibCycleValue): int16 =
  ## 265 and 266: 256 plus the column number.
  CodeOtherBase + 9 + int16(ord(v))

func segyGroundForceCode*(which: VibSet, primary = vsB): int16 =
  ## 20 for the ground force of the `primary` set, 267 for the other's.
  if which == primary: CodeGroundForce else: CodeGroundForceOther

func segdChannelType*(
    c: VibChannel, primary = vsB, reference = sctSourceRefSweep
): SegdChannelType =
  ## The SEG-D Rev 3 channel type: source reference sweep (0x96, or `reference`), base
  ## plate (0x95) and mass (0x99) of the `primary` set, valve (0x9B), excitation (0x9A)
  ## for the drive, other (0x97) for everything else.
  case c
  of vcReference:
    reference
  of vcBaseplateA:
    (if primary == vsA: sctSourceBasePlate else: sctSourceOther)
  of vcMassA:
    (if primary == vsA: sctSourceMass else: sctSourceOther)
  of vcBaseplateB:
    (if primary == vsB: sctSourceBasePlate else: sctSourceOther)
  of vcMassB:
    (if primary == vsB: sctSourceMass else: sctSourceOther)
  of vcValve:
    sctSourceValve
  of vcDrive:
    sctSourceExcitation
  else:
    sctSourceOther

proc fail*(s: VibInfo, what: string) {.noinline, noreturn.} =
  ## Raises `VibWriteError`: the number of the file of `s`, then `what`.
  raise newException(
    VibWriteError,
    "vib file " & (
      if s.nameNumber >= 0:
        $s.nameNumber
      else: "(unnumbered)"
    ) & ": " & what,
  )

func recordOf*(s: VibInfo, opts: VibWriteOptions): int64 =
  ## The record number written: the caller's, else the file name's, else 1.
  if opts.record >= 0:
    opts.record
  elif s.nameNumber >= 0:
    s.nameNumber
  else:
    1

func hasTrigger*(s: VibShot): bool =
  ## Whether the trigger frame is known, estimated or given.
  not s.triggerFrame.isNaN

func originFrame*(s: VibShot, opts: VibWriteOptions): float64 =
  ## The frame that is t = 0.
  if opts.timeAxis == vaTrigger and s.hasTrigger: s.triggerFrame else: 0.0

type ClockTime* = tuple[seconds: int64, nanosecond: int]
  ## A clock time: the seconds of `posixSeconds` and the nanoseconds after them.

func headerClock*(s: VibShot, opts: VibWriteOptions): ClockTime =
  ## The date and time of the headers, in seconds and nanoseconds without a float in
  ## between: the time of t = 0 when the trigger time is known and the shot has a trigger
  ## frame, else the second the recording began.
  let atTrigger = opts.timeAxis == vaTrigger and s.hasTrigger
  if s.triggerKnown and (atTrigger or s.hasTrigger):
    result = (posixSeconds(s.trigger), s.trigger.nanosecond)
    if not atTrigger:
      # t = 0 is the first frame: the trigger frame earlier than the trigger
      let back = int64(round(s.triggerFrame * s.sampleIntervalUs * 1000))
      let ns = int64(result.nanosecond) - back
      result.seconds += floorDiv(ns, 1_000_000_000'i64)
      result.nanosecond = int(floorMod(ns, 1_000_000_000'i64))
  else:
    result = (posixSeconds(s.start), 0)

func statusOf(code: int16, major: int): TraceStatus =
  ## The status the SEG-Y writer keeps a code for: it writes a code only when it says
  ## what the status says (`segyStatus` of parseSEG). Rev 0 defines codes 1 to 8 only,
  ## so there every code but 1 stays unknown; from Rev 1 the codes 18 to 22 are
  ## auxiliary and the codes above 22 ("optional use") have no status. Unknown is what
  ## lets those codes reach the file.
  if major == 0:
    result = if code == 1: tsLive else: tsUnknown
  else:
    case code
    of 18 .. 22:
      result = tsAuxiliary
    of 1:
      result = tsLive
    else:
      result = tsUnknown

func toTraceKeys*(
    s: VibShot,
    code: int16,
    channel: int,
    opts = VibWriteOptions(),
    firstFrame = 0,
    segyMajor = 1,
): TraceKeys =
  ## The keys of trace number `channel` (from 1) of `s` in parseSEG's shape: the record
  ## number, the trace `code`, its status for SEG-Y revision `segyMajor` (see
  ## `statusOf`: auxiliary for codes 18 to 22, unknown for the codes above 22, and in
  ## Rev 0 for every code but 1), the interval as `s` says, the time of sample
  ## `firstFrame` as `t0Ms` (see `parseSSVIB/toseg` on the time axis) and as `time` the
  ## time of t = 0 when the trigger time is known and the shot has a trigger frame, else
  ## the second the recording began. No position, line or station.
  result = initTraceKeys()
  result.record = float64(recordOf(s, opts))
  result.channel = float64(channel)
  result.traceCode = code
  result.status = statusOf(code, segyMajor)
  result.intervalUs = s.sampleIntervalUs
  result.t0Ms = (float64(firstFrame) - originFrame(s, opts)) * s.sampleIntervalUs / 1000
  let clock = headerClock(s, opts)
  result.time = float64(clock.seconds) + float64(clock.nanosecond) / 1e9

func meanOf[T](v: openArray[T], first: int): float64 =
  var sum = 0.0
  for i in first ..< v.len:
    sum += float64(v[i])
  if v.len > first:
    sum / float64(v.len - first)
  else:
    0.0

proc plan*(s: VibShot, opts: VibWriteOptions, segd: bool): seq[TracePlan] =
  ## The traces to write, in order, with their codes.
  result = @[]
  if opts.externalConverter:
    # the converter's order: reference, baseplate, mass and ground force of set A,
    # the same of set B, torque motor, valve, mass displacement, drive, per-cycle values
    result.add TracePlan(kind: tkChannel, channel: vcReference, name: $vcReference)
    for c in [vcBaseplateA, vcMassA]:
      result.add TracePlan(kind: tkChannel, channel: c, name: $c)
    result.add TracePlan(
      kind: tkGround,
      which: vsA,
      name: "ground force, estimated, from accelerometer set A",
    )
    for c in [vcBaseplateB, vcMassB]:
      result.add TracePlan(kind: tkChannel, channel: c, name: $c)
    result.add TracePlan(
      kind: tkGround,
      which: vsB,
      name: "ground force, estimated, from accelerometer set B",
    )
    for c in [vcTorqueMotor, vcValve, vcMassStroke, vcDrive]:
      result.add TracePlan(kind: tkChannel, channel: c, name: $c)
    for v in VibCycleValue:
      result.add TracePlan(kind: tkCycle, cycle: v, name: $v)
    for i in 0 ..< result.len:
      result[i].code = ConverterCodes[i]
      result[i].segd = sctSourceOther
  else:
    var channels: array[VibChannel, TracePlan]
    for c in VibChannel:
      channels[c] = TracePlan(
        kind: tkChannel,
        channel: c,
        code: segyTraceCode(c, opts.primary),
        segd: segdChannelType(c, opts.primary, opts.segdReference),
        name: $c,
      )
    var cycles: seq[TracePlan] = @[]
    if opts.cycleValues:
      for v in VibCycleValue:
        cycles.add TracePlan(
          kind: tkCycle,
          cycle: v,
          code: segyTraceCode(v),
          segd: sctSourceOther,
          name: $v,
        )
    var grounds: array[VibSet, TracePlan]
    for which in VibSet:
      grounds[which] = TracePlan(
        kind: tkGround,
        which: which,
        code: segyGroundForceCode(which, opts.primary),
        segd: (if which == opts.primary: sctSourceSigEstimated else: sctSourceOther),
        name: "ground force, estimated, from accelerometer set " & $which,
      )
    let other = if opts.primary == vsA: vsB else: vsA
    case opts.traceOrder
    of voFile:
      for c in VibChannel:
        if c in opts.channels:
          result.add channels[c]
      result.add cycles
      for which in [opts.primary, other]:
        if which in opts.groundForce:
          result.add grounds[which]
    of voForces:
      if vcReference in opts.channels:
        result.add channels[vcReference]
      for which in [opts.primary, other]:
        let (bp, rm) =
          if which == vsA:
            (vcBaseplateA, vcMassA)
          else:
            (vcBaseplateB, vcMassB)
        if rm in opts.channels:
          result.add channels[rm]
        if bp in opts.channels:
          result.add channels[bp]
        if which in opts.groundForce:
          result.add grounds[which]
      for c in [vcTorqueMotor, vcValve, vcMassStroke, vcDrive]:
        if c in opts.channels:
          result.add channels[c]
      result.add cycles

type TraceUnit* = enum
  ## The unit of a trace's samples. The shot block holds its number, the text header its
  ## words.
  tuCounts = "counts"
  tuPoundCounts = "pound-counts"
  tuLbf = "lbf"
  tuG = "g"
  tuPercent = "percent"
  tuAsStored = "as stored"
  tuUnknown = "unit unknown"

func unitOf*(p: TracePlan, opts: VibWriteOptions): TraceUnit =
  ## The unit that the samples of trace `p` have with `opts`.
  let physical = opts.units == vuPhysical or opts.externalConverter
  if not physical:
    return (if p.kind == tkGround: tuPoundCounts else: tuCounts)
  case p.kind
  of tkCycle:
    tuAsStored
  of tkGround:
    tuLbf
  of tkChannel:
    case p.channel
    of vcReference:
      tuLbf
    of vcBaseplateA, vcMassA, vcBaseplateB, vcMassB:
      if opts.force or opts.externalConverter: tuLbf else: tuG
    of vcTorqueMotor, vcValve, vcMassStroke:
      tuPercent
    of vcDrive:
      tuUnknown

func columnsOf(p: TracePlan): tuple[a, b: VibChannel] =
  ## The baseplate and reaction-mass channels of a ground force trace.
  if p.which == vsA:
    (vcBaseplateA, vcMassA)
  else:
    (vcBaseplateB, vcMassB)

type Factors* = tuple[f, m, f2, m2: float64]
  ## The factors and means of one trace: see `factorsOf`.

proc factorsOf*(s: VibShot, p: TracePlan, opts: VibWriteOptions): Factors =
  ## What turns the counts of trace `p` into its samples: `f * (c - m)` for a column
  ## `c`, `f * (bp - m) + f2 * (rm - m2)` for a ground force; `f2` and `m2` are NaN for a
  ## column. `checkScale` (toseg.nim) first tries each `scaleOf` called here, and has to
  ## be told of a new one.
  let first = if opts.externalConverter: opts.converterCut else: 0
  let removeMean = opts.removeMean or opts.externalConverter
  let physical = opts.units == vuPhysical or opts.externalConverter
  result = (1.0, 0.0, NaN, NaN)
  case p.kind
  of tkChannel:
    if removeMean:
      result.m = meanOf(s.data[p.channel], first)
    if physical:
      result.f = scaleOf(s, p.channel, opts.scale, opts.force or opts.externalConverter)
  of tkCycle:
    if removeMean:
      result.m = meanOf(s.cycle[p.cycle], first)
  of tkGround:
    let (bp, rm) = columnsOf(p)
    result.m =
      if removeMean:
        meanOf(s.data[bp], first)
      else:
        0.0
    result.m2 =
      if removeMean:
        meanOf(s.data[rm], first)
      else:
        0.0
    # the weights, in pounds-force per count when physical, else the plain weights
    result.f =
      if physical:
        scaleOf(s, bp, opts.scale, true)
      else:
        float64(s.header.baseplateLb)
    result.f2 =
      if physical:
        scaleOf(s, rm, opts.scale, true)
      else:
        float64(s.header.massLb)

proc outTraces*(
    s: VibShot, opts: VibWriteOptions, segd, exactTime: bool, major = 1
): seq[OutTrace] =
  ## The traces to write: keys, samples and SEG-D channel type of each.
  result = @[]
  let first = if opts.externalConverter: opts.converterCut else: 0
  let n = s.len - first
  let clock = headerClock(s, opts)
  var number = 0
  for p in plan(s, opts, segd):
    inc number
    let (f, m, f2, m2) = factorsOf(s, p, opts)
    var v = newSeq[float32](n)
    case p.kind
    of tkChannel:
      for i in 0 ..< n:
        v[i] = float32(f * (float64(s.data[p.channel][first + i]) - m))
    of tkCycle:
      for i in 0 ..< n:
        v[i] = float32(f * (float64(s.cycle[p.cycle][first + i]) - m))
    of tkGround:
      let (bp, rm) = columnsOf(p)
      for i in 0 ..< n:
        v[i] = float32(
          f * (float64(s.data[bp][first + i]) - m) +
            f2 * (float64(s.data[rm][first + i]) - m2)
        )
    var k = toTraceKeys(s, p.code, number, opts, first, major)
    if segd:
      k.status = tsAuxiliary
    if exactTime:
      k.time = float64(clock.seconds)
    result.add OutTrace(keys: k, samples: v, channelType: p.segd)
