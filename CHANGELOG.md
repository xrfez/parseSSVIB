# Changelog

## Unreleased

- Compare `VibTime` values to the nanosecond with `<` and `<=`, and convert them to and
  from `std/times.Time` with `toTime` and `toVibTime`. Conversion to `VibTime` uses
  allocation-free UTC arithmetic. Use `inTriggerWindow` to check whether a `.dat` file's
  trigger time fits the shot, with ends accurate to about a microsecond for dates near now.
- Use `hasTrigger` to check for a trigger frame and `setTriggerFrame` to supply one
  when you only know the frame.
- Catch `VibError, IOError` to handle refusals and I/O errors in a batch.
  `VibFormatError` and `VibWriteError` now derive from `VibError`, which derives from
  `ValueError`. An existing `except ValueError` still catches the same errors and now
  also catches those subclasses. Put handlers for `VibFormatError` and `VibWriteError`
  before `except ValueError` so their handlers still run.
- `VibDiagnosticsError` is an `IOError` with diagnostics from parseSEG after the
  output file was finished. Keep the file and review the diagnostics.
- `import parseSSVIB/decode` also makes the decoder's data types and exceptions available.
- The SEG-Y and SEG-D writers can be called from Nim `{.thread.}` procs.
- A refusal (`VibFormatError`, `VibIncompleteError`, `VibWriteError`, or the `IOError` for a file that cannot be read or a folder that cannot be made) no longer leaves an ORC cycle buffer behind when its thread exits.
- `writeSegyTraces` refuses the external converter's traces in SEG-Y Rev 0 before appending any traces.
- `writeSegyTo` refuses SEG-Y Rev 0 with the vendor layout before it makes the folder.
- The `cannot create` messages from `writeSegyTo` and `writeSegdTo` keep the first
  line of the file system error.
- The message of a `VibFormatError` or `VibIncompleteError` from `readVib`, `readVibInto` and `readVibInfo` begins with the path of the file. The `IOError` for a file that cannot be opened names the path once, not twice.

## 0.1.3

- The text header of a SEG-Y file names the package's version. It named 0.1.0 (the first release) in every SEG-Y file written without a text of the caller's own; it now names the version of parseSSVIB.nimble. Nothing else in the file changes.
- Tested with parseSEG 0.30.0 and Nim 2.4.4; parseSEG 0.28.0 is still enough.

## 0.1.2

- Needs parseSEG 0.28.0. Its SEG-D writer leaves out a trace's Timestamp block when the record's time zero and the start delay already give the first sample's instant, so a SEG-D file is 32 bytes shorter for each trace. Read back, a trace's `time` is the shot's time zero (`timeOrigin` is `toRecordTimeZero`), `t0Ms` the start delay and `firstSampleUs` the first sample's instant. SEG-Y files are unchanged.

## 0.1.1

- Needs parseSEG 0.21.1. A SEG-D file read back gives each trace the instant of its first sample; the record's time zero is read with `recordTimeZeroUs`. SEG-Y files are unchanged. A SEG-D file's Timestamp blocks now hold the first sample's instant (the record's time zero plus the start delay); its length and its other bytes are unchanged.

## 0.1.0 - 2026-11-22

- Decoder for a vibrator controller's `.vib` signature files: `parseVib`, `readVib`,
  `decodeInto` and `readVibInto` (a shot and a buffer kept between files),
  `parseVibInfo` and `readVibInfo` (the header and the frame count from 47 bytes, for
  file lists), `vibKind`, `looksLikeVib`, `vibFileStem`, `serialFromPath`.
- Channels: reference, two accelerometer sets (baseplate and reaction mass), torque-motor
  current, valve and mass displacement, drive (raw counts) and the two per-cycle float
  values, exactly as recorded.
- Refuses every damaged file with `VibFormatError` or `VibIncompleteError`; empty files
  and the other kind of `.vib` file (6 values per record) are recognised and refused.
  A copy cut short can be read with `allowIncomplete`.
- The trigger estimated from the reference: `fitSweep` fits a linear sweep to its zero
  crossings and gives the trigger frame with its formal uncertainty, the start frequency
  and the rate; `endsInSweep` flags a stopped recording; `setTrigger` and
  `triggerWindow` take and give the numbers for pairing with the `.dat` file of the sweep.
- `scaleOf`, `physical` and `groundForce`: counts to pounds-force, g and percent from
  the header and constants the caller gives (no built-in constant), and the computed
  ground force of an accelerometer set.
- Writers for SEG-Y and SEG-D through parseSEG: `writeSegy`, `writeSegd`, `writeSegyTo`,
  `writeSegdTo`, `writeSegyTraces`, `writeSegdTraces`, with options for units, mean
  removal, channels, per-cycle values, ground forces, the time axis (trigger at t = 0,
  or all frames from the first) and the external converter's 13 traces.
- Samples and the computed ground force are written as recorded; no option changes a
  sign.
- Benchmark in `bench/`, a libFuzzer target in `tests/fuzz/`.
- `VibWriteOptions.traceOrder`: `voFile` (the default, unchanged) or `voForces`, the
  roles in the order of a `.dat` file's channels (reference, reaction mass, baseplate and
  ground force of the primary set, then the other set's, hydraulics and drive, per-cycle
  values).
- The shot block (`VibWriteOptions.vendorLayout`, on by default): every value of the
  record that is not a sample goes into the file as a 1280-byte block (`shotBlock`), as
  the binary stanza `parseSSVIB:Shot v1` in SEG-Y (card 37 names it) and as the record's
  external header in SEG-D, with a table of the traces written and the file's header
  verbatim. `addShotBlock` and `withVibShotCard` serve a writer of many shots;
  `VibWriteOptions.datFileNumber` writes the number of the paired `.dat` file as given.
  The vendor maps `parseSSVIB-segy-1` and `parseSSVIB-segd-1` in `vendormaps/` decode it
  by field name through parseSEG. SEG-Y Rev 0 has no stanzas: `writeSegy` refuses it with
  the layout (set `vendorLayout` to false).
- `writeSegdTo` passes the serial to the text and the block, as `writeSegyTo` does.
- Needs parseSEG 0.19.1.
