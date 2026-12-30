# Read a `.vib` file

```nim
import std/os
import parseSSVIB/decode

for path in commandLineParams():
  try:
    let shot = readVib(path)
    echo path.extractFilename, ": recording began ", shot.start
    echo shot.len, " frames, one every ", shot.sampleIntervalUs, " us"
    let reference = shot.samples(vcReference) # seq[float32], one value a frame
    echo "largest reference value: ", max(reference), " counts"
  except VibError, IOError:
    echo getCurrentExceptionMsg()
```

For a synthetic file it prints:

```text
0001.VIB: recording began 2001-02-03T04:05:06.000000Z
6601 frames, one every 500.0 us
largest reference value: 15000.0 counts
```

`parseVib` does the same for bytes you already hold; its messages name no file. [What an error
means](../limits.md#what-an-error-means) lists what the messages say and what to do.

## What a file holds

A signature file is a 47-byte header and then fixed 26-byte frames to its end, little-endian,
one frame per 0.5 ms. It has no blocks, no checksums and no sample count. The header holds the
weights and calibrations of the vibrator and the second the recording began. A frame holds one
sample of nine 16-bit channels and two `float32` values.

| Where | What |
|---|---|
| `shot.data[channel]` | the counts, `int16`, exactly as recorded |
| `shot.samples(channel)` | the same as `float32`, exact for every 16-bit count |
| `shot.cycle[value]` | a per-cycle value, `float32`, as stored |
| `shot.header` | the weights (`holdDownLb`, `baseplateLb`, `massLb`), the accelerometer sensitivities, the valve and mass calibrations, two numbers of unknown meaning, and the 47 bytes themselves (`raw`) |
| `shot.start` | the second the recording began, UTC. It is not the trigger |
| `shot.nameNumber` | the digits of a `NNNN.VIB` file name; -1 for another name |
| `shot.endsInSweep` | true when the record stops inside the sweep: a stopped recording, or a copy cut at a frame's end |

## The channels

| Channel | What it is |
|---|---|
| `vcReference` | the reference (pilot) |
| `vcBaseplateA`, `vcMassA` | baseplate and reaction-mass acceleration, set A |
| `vcBaseplateB`, `vcMassB` | the same, set B |
| `vcTorqueMotor` | torque-motor current |
| `vcValve` | valve displacement |
| `vcMassStroke` | mass displacement |
| `vcDrive` | drive output (probable) |
| `vvDriveRatio` | a value the controller updates once per sweep cycle; it tracks drive / ground force |
| `vvCycle2` | the other per-cycle value; its meaning is unknown |

**Sets A and B.** The two accelerometer sets are two acquisition paths of the vibrator's motion.
Which path runs through the controller's electronics is not known. Set A is the set the
controller's QC report follows (probable). Set B is the set the `.dat` file of the same sweep
records, and the library's default.

## The trigger

The file does not say which frame is the trigger. `readVib` estimates it from the reference: the
controller starts the sweep's phase at the trigger, so a straight-line sweep fitted to the zero
crossings of the reference gives the instant of phase 0, to a fraction of a frame.

`shot.hasTrigger` tells you whether a trigger frame is known. `shot.triggerSource` gives its source.

| `triggerSource` | `triggerFrame` | `triggerSigmaFrames` |
|---|---|---|
| `tsEstimated` | the fit's | the fit's formal error, one sigma, in frames |
| `tsGiven` | yours, by `setTriggerFrame` or `setTrigger` | NaN |
| `tsNone` | NaN: unknown | NaN |

```nim
import std/os
import parseSSVIB

# From the .dat file of the same sweep: the exact trigger time, UTC.
const trigger = VibTime(
  year: 2001, month: 2, day: 3, hour: 4, minute: 5, second: 6, nanosecond: 789_000_000
)

for path in commandLineParams():
  var shot = readVib(path)
  case shot.triggerSource
  of tsNone:
    echo "no trigger: the reference is not a linear sweep"
  of tsEstimated, tsGiven:
    echo "trigger at frame ", shot.triggerFrame, " +- ", shot.triggerSigmaFrames
    echo "sweep from ", shot.sweep.startHz, " Hz, ", shot.sweep.rateHzPerS, " Hz/s"
  if shot.inTriggerWindow(trigger):
    shot.setTrigger(trigger) # the time only: the estimated frame stays
    echo "trigger time ", shot.trigger
  else:
    echo "that trigger time belongs to another file"
```

```text
trigger at frame 600.372810846889 +- 0.0017664805487348494
sweep from 20.000108977435037 Hz, 29.999949084537377 Hz/s
trigger time 2001-02-03T04:05:06.789000Z
```

(The synthetic sweep started at frame 600.37, at 20 Hz and 30 Hz/s.)

**When there is no estimate.** The fit needs a linear sweep whose phase starts at the trigger. A
pulse or a sweep that is not linear gives none. Neither does a reference with fewer than 200
zero crossings, or one where a crossing lies more than 0.05 cycles off the fit. `findTrigger =
false` skips the fit.

**What the sigma leaves out.** It is the fit's formal error. It does not include a constant offset
of up to about 0.02 frames that a controller's reference can have against the trigger: the scatter
to expect is wider than the stated sigma. The fit assumes a clean reference at full scale and a
sweep of a few hundred crossings. A short logarithmic sweep can pass its checks and still be a few
frames off.

**When you know better.** The exact trigger time is in the `.dat` file of the same sweep.
`setTrigger(shot, time)` records it and keeps the estimated frame. `setTrigger(shot, time, frame)`
replaces the frame too. Use `setTriggerFrame(shot, frame)` when you only know the frame.
Use `inTriggerWindow(shot, time)` to check that a `.dat` file's time falls within the shot's
window, including both ends. `triggerWindow` gives those ends in POSIX seconds, accurate to about
a microsecond for dates near now. `setTrigger` accepts valid dates outside the window.

Compare `VibTime` values with `<` and `<=` at nanosecond precision. `toTime` and `toVibTime`
convert between `VibTime` and `std/times.Time` in UTC. `toTime` maps a leap second to the first
second of the next minute with the same nanoseconds. An invalid date gives a meaningless time, so
check `triggerKnown` before converting a shot's `trigger`. `toVibTime` also converts dates before
1970 and after 9999, which `setTrigger` refuses.

## Units

The samples are raw counts. The header holds weights and calibrations, but the file does not say
what one count is worth, and the library does not guess: you give those constants in a `VibScale`.

| Channel | Physical value | Constant it needs |
|---|---|---|
| reference | pounds-force: count x hold-down weight / 32767 | none |
| accelerations | g: count x constant / sensitivity; pounds-force: times the weight of the baseplate or the reaction mass (the default, `force = true`) | `accMvPerCount` |
| torque-motor current | percent: count x constant | `torquePctPerCount` |
| valve, mass displacement | percent: count x constant / calibration | `lvdtFactor` |
| drive output | count x constant, unit unknown | `drivePerCount` |

`physical(shot, channel, scale)` gives the values, `scaleOf` the factor alone.

**Ground force.** `groundForce(shot)` computes baseplate weight x baseplate acceleration +
reaction-mass weight x reaction-mass acceleration, for set B unless you name `vsA`. It is an
estimate made from weights and accelerations, not a reading of the ground. Without a constant it
is in pound-counts: the same shape, in proportion to pounds-force. With `accMvPerCount` it is in
pounds-force, as good as the constant.

```nim
import std/os
import parseSSVIB

# Made-up constants: put your controller's own here.
const scale = VibScale(accMvPerCount: 0.5, torquePctPerCount: 0.125)

for path in commandLineParams():
  let shot = readVib(path)
  echo "reference:    ", max(shot.physical(vcReference, scale)), " lbf"
  echo "baseplate B:  ", max(shot.physical(vcBaseplateB, scale, force = false)), " g"
  echo "ground force: ", max(shot.groundForce), " pound-counts"
  echo "ground force: ", max(shot.groundForce(vsB, scale)), " lbf"
```

```text
reference:    18311.105 lbf
baseplate B:  113.625 g
ground force: 39016000.0 pound-counts
ground force: 975400.0 lbf
```
