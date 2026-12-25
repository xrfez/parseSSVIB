## The bytes of the shot block: a part of `parseSSVIB/toseg`, for its use only. Callers
## import `parseSSVIB`, which has the public names of this module (`VibShotBlockBytes`
## and `VibShotMagic`) and `shotBlock`, which checks a shot and returns its block; the
## rest may change with any version.
##
## `checkBlockFields` refuses a shot with a value the block has no room for; `buildBlock`
## lays the block out, as the vendor maps in `vendormaps/` read it. The block is
## big-endian, except the file's own 47 header bytes in it, and holds no samples.

import std/strutils
import ./[decode, traceplan, types]

const
  ShotLayoutVersion = 1
  MaxTableTraces = 16 ## slots of the shot block's trace table
  TableAt = 320 ## 0-based offset of the trace table
  TableEntryBytes = 48
  HeaderAt = 256 ## 0-based offset of the file's 47 header bytes
  WhyAt = 1088
  WhyBytes = 76
  None32 = 4_294_967_295'i64 ## the block's "none" for a 32-bit number

const
  VibShotBlockBytes* = 1280 ## the size of the shot block (40 SEG-D blocks of 32 bytes)
  VibShotMagic* = "SSVIBSHT"
    ## its first eight bytes, which the SEG-D map recognises it by

func incompleteWords(why: string): string =
  ## `why` cut at the last space within 76 characters: the room the block has.
  if why.len <= WhyBytes:
    result = why
  else:
    let at = why.rfind(' ', 0, WhyBytes)
    result =
      if at > 0:
        why[0 ..< at]
      else:
        why[0 ..< WhyBytes]

proc checkBlockFields*(s: VibShot, opts: VibWriteOptions) =
  ## The shot block holds 32-bit fields, a trigger time in bytes and a table of 16
  ## traces: refuse what does not fit, in words, rather than write a wrapped number.
  const hint = " (set vendorLayout to false to write the file without it)"
  # `checkOptions` of parseSSVIB/toseg refuses the record number and the converter cut
  # first: for those this is a second line.
  for (name, v) in [
    ("record number", recordOf(s, opts)),
    ("frame count", int64(s.len)),
    ("converter cut", int64(if opts.externalConverter: opts.converterCut else: 0)),
    ("tail", int64(s.tailBytes)),
  ]:
    if v < 0 or v > None32:
      fail(
        s,
        "the " & name & " " & $v & " does not fit the 32 bits of the shot block" & hint,
      )
  # Of these, `checkOptions` itself refuses a `.dat` file number below -1, and a name number
  # too large for a SEG-Y record number when it serves as one. The rest is refused here:
  # for `shotBlock` always, for the other callers of `checkOptions` (the writers and
  # `textCards`) with `vendorLayout`.
  for (name, v) in [
    ("name number", s.nameNumber),
    ("controller serial", opts.controllerSerial),
    ("paired .dat file number", opts.datFileNumber),
  ]:
    if v != -1 and (v < 0 or v >= None32):
      fail(
        s,
        "the " & name & " " & $v & " is not -1 or between 0 and " & $(None32 - 1) &
          ", which the shot block holds" & hint,
      )
  if s.triggerKnown:
    let t = s.trigger
    if t.year notin 0 .. 65535 or t.month notin 0 .. 255 or t.day notin 0 .. 255 or
        t.hour notin 0 .. 255 or t.minute notin 0 .. 255 or t.second notin 0 .. 255 or
        t.nanosecond notin 0 .. 999_999_999:
      fail(s, "the trigger time " & $t & " does not fit the shot block" & hint)
  # The plan has at most 13 traces, so no caller reaches this line today.
  if plan(s, opts, false).len > MaxTableTraces:
    fail(s, "the shot block's trace table holds " & $MaxTableTraces & " traces" & hint)

proc putBe(b: var seq[byte], at, width: int, v: uint64) =
  for i in 0 ..< width:
    b[at + i] = byte((v shr (8 * (width - 1 - i))) and 0xFF)

proc putFloat(b: var seq[byte], at: int, v: float64) =
  putBe(b, at, 8, cast[uint64](v))

proc putId(b: var seq[byte], at: int, v: int64) =
  ## A 32-bit number the caller may leave out: -1 is the block's "none".
  putBe(
    b,
    at,
    4,
    if v < 0:
      uint64(None32)
    else:
      uint64(v),
  )

proc buildBlock*(s: VibShot, opts: VibWriteOptions): seq[byte] =
  ## The shot block's bytes, nothing checked (`parseSSVIB/toseg`'s `checkOptions` and
  ## `checkBlockFields` did).
  result = newSeq[byte](VibShotBlockBytes)
  let first = if opts.externalConverter: opts.converterCut else: 0
  for i, c in VibShotMagic:
    result[i] = byte(c)
  putBe(result, 8, 2, ShotLayoutVersion)
  putBe(result, 10, 2, VibShotBlockBytes)
  putBe(result, 12, 4, uint64(recordOf(s, opts)))
  putId(result, 16, s.nameNumber)
  putId(result, 20, opts.controllerSerial)
  putId(result, 24, opts.datFileNumber)
  result[28] = byte(ord(s.complete))
  result[29] = byte(ord(s.endsInSweep))
  let plans = plan(s, opts, false)
  result[30] = byte(plans.len)
  result[31] = 0 # polarity: always as recorded
  putBe(result, 32, 4, uint64(s.len))
  putBe(result, 36, 4, uint64(first))
  putBe(result, 40, 4, uint64(s.len - first))
  putBe(result, 44, 4, uint64(s.tailBytes))
  putFloat(result, 48, s.sampleIntervalUs)
  putFloat(
    result, 56, (float64(first) - originFrame(s, opts)) * s.sampleIntervalUs / 1000
  )
  let clock = headerClock(s, opts)
  putBe(result, 64, 8, cast[uint64](clock.seconds))
  putBe(result, 72, 4, uint64(clock.nanosecond))
  result[76] = byte(ord(opts.timeAxis))
  result[77] = byte(if opts.timeAxis == vaTrigger and s.hasTrigger: 0 else: 1)
  result[78] = byte(ord(s.triggerSource))
  result[79] = byte(ord(s.triggerKnown))
  putFloat(result, 80, s.triggerFrame)
  putFloat(result, 88, s.triggerSigmaFrames)
  if s.triggerKnown:
    let t = s.trigger
    putBe(result, 96, 2, uint64(t.year))
    result[98] = byte(t.month)
    result[99] = byte(t.day)
    result[100] = byte(t.hour)
    result[101] = byte(t.minute)
    result[102] = byte(t.second)
    putBe(result, 104, 4, uint64(t.nanosecond))
  let w = s.sweep
  result[112] = byte(ord(w.valid))
  putBe(result, 116, 4, uint64(max(0, min(w.crossings, int(None32)))))
  putFloat(result, 120, w.triggerFrame)
  putFloat(result, 128, w.triggerSigmaFrames)
  putFloat(result, 136, w.startHz)
  putFloat(result, 144, w.rateHzPerS)
  putFloat(result, 152, w.residualCycles)
  putFloat(result, 160, w.rmsCycles)
  result[168] = byte(ord(opts.units))
  result[169] = byte(ord(opts.force))
  result[170] = byte(ord(opts.removeMean))
  result[171] = byte(ord(opts.cycleValues))
  for which in opts.groundForce:
    result[172] = result[172] or byte(1 shl ord(which))
  result[173] = byte(ord(opts.primary))
  result[174] = byte(ord(opts.traceOrder))
  result[175] = byte(ord(opts.externalConverter))
  result[176] = byte(ord(opts.segdReference))
  var bits = 0'u64
  for c in opts.channels:
    bits = bits or (1'u64 shl ord(c))
  putBe(result, 178, 2, bits)
  putFloat(result, 180, opts.scale.accMvPerCount)
  putFloat(result, 188, opts.scale.torquePctPerCount)
  putFloat(result, 196, opts.scale.lvdtFactor)
  putFloat(result, 204, opts.scale.drivePerCount)
  for i, v in s.header.raw:
    result[HeaderAt + i] = v
  for i, p in plans:
    let at = TableAt + TableEntryBytes * i
    let (f, m, f2, m2) = factorsOf(s, p, opts)
    result[at] = byte(i + 1)
    result[at + 1] = byte(
      case p.kind
      of tkChannel:
        ord(p.channel)
      of tkCycle:
        9 + ord(p.cycle)
      of tkGround:
        11 + ord(p.which)
    )
    putBe(result, at + 2, 2, uint64(cast[uint16](p.code)))
    result[at + 4] = byte(ord(p.segd))
    result[at + 5] = byte(ord(unitOf(p, opts)))
    putFloat(result, at + 8, f)
    putFloat(result, at + 16, m)
    putFloat(result, at + 24, f2)
    putFloat(result, at + 32, m2)
  let why = incompleteWords(s.incompleteWhy)
  for i in 0 ..< WhyBytes:
    # blanks, so that the map's `(trim right)` gives the words alone
    result[WhyAt + i] =
      if i < why.len:
        byte(why[i])
      else:
        0x20
