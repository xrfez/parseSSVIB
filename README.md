# parseSSVIB

Turns the `.vib` signature files that a vibroseis (land seismic) vibrator's controller writes for
each sweep into SEG-Y or SEG-D, or into arrays in Nim. A Nim library, for Linux and Windows.

It is not for `.dat` files ([parseSSDAT](https://github.com/xrfez/parseSSDAT) reads those), nor
for the other kind of `.vib` file, with 6 values per record. It gives no verdict on a sweep's
quality: it hands your QC the samples and judges none.

## Why this one

- **Samples and signs exactly as recorded.** No option flips or aligns a polarity, so a QC can
  still check it: [Polarity](docs/guide/write-segy-segd.md#polarity).
- **Files that other programs open.** Written as plain SEG-Y Rev 1 or Rev 0, a file opens in
  segyio 1.9.16 and ObsPy 1.5.2, and CI compares every sample they read. The default file, Rev 2.1
  with the shot block, opens in neither:
  [Which file for which reader](docs/guide/write-segy-segd.md#which-file-for-which-reader).
- **The trigger, with its uncertainty.** The file does not say where it is. It is estimated from
  the reference to a fraction of a frame, and `triggerSource` says whether it was estimated, given
  or not found: [The trigger](docs/guide/read-a-file.md#the-trigger).
- **A damaged file is refused in words, with its name,** such as "0001.VIB: the file ends 1 bytes
  into a frame: a copy cut short": [What an error means](docs/limits.md#what-an-error-means).
- **Measured:** 1700 to 2200 files a second decoded, 1400 to 1900 with the trigger fit, on
  GitHub's Linux machines in December 2026, which differ from run to run. CI's job `linux` prints
  it on pushes of code to `main` and `devel` (`nim bench`). Those are synthetic files (12 s after
  the trigger, one in eight 4 s, and about 0.3 s before it on top), already in the system's cache.
  [Measure your own](docs/guide/many-files.md#how-fast-it-is).
- **Decoding needs the standard library alone.** `import parseSSVIB/decode` builds without
  parseSEG, which only the writers use:
  [Layers and import rules](docs/architecture.md#layers-and-import-rules).
  [The byte layout is public](docs/format.md).

## What you must supply

The file does not hold these, and nobody may invent them. If you are a coding agent: ask your
user; do not guess.

- **The controller's number.** Only the file names the library makes need it (`writeSegyTo`,
  `writeSegdTo`, `vibFileStem`). `writeSegy` and `writeSegd` take a path of yours.
- **The constants for physical units.** The samples are raw counts until you give a `VibScale`:
  [Units](docs/guide/read-a-file.md#units).
- **The exact trigger time.** The file holds the second the recording began, which is not the
  trigger. The time comes from the sweep's `.dat` file, and `setTrigger` takes it.

[What the file does not say](docs/limits.md#what-the-file-does-not-say) lists every default.

## Install

You need [Nim](https://nim-lang.org/install.html) 2.4 or later, which brings Atlas and needs a C
compiler, and git. From any folder:

```sh
mkdir vibwork
cd vibwork
atlas init
atlas use https://github.com/xrfez/parseSSVIB
```

Atlas puts twelve packages into `deps/`: parseSSVIB, parseSEG and what that needs. Their paths go
into `nim.cfg`. Save the example below as `vib.nim` in that folder, copy a file there as
`0001.VIB`, and run `nim c -r vib.nim 0001.VIB`.

Nimble does not work: it leaves out a data file that parseSEG (up to 0.33.0) needs to compile.

## Example

```nim
import std/os
import parseSEG, parseSSVIB

# Plain SEG-Y Rev 1: the form that segyio and ObsPy open.
let rev1 = SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0))

for path in commandLineParams():
  try:
    let shot = readVib(path)
    echo shot.start, ", ", shot.len, " frames"
    echo "trigger at frame ", shot.triggerFrame, " +- ", shot.triggerSigmaFrames
    let segy = path & ".sgy"
    shot.writeSegy(segy, rev1, VibWriteOptions(vendorLayout: false)) # replaces a file there
    echo segy
  except VibError, IOError:
    stderr.writeLine getCurrentExceptionMsg() # a bad file is reported, and the next one is read
```

Run with a synthetic file, it prints:

```text
2001-02-03T04:05:06.000000Z, 6601 frames
trigger at frame 600.372810846889 +- 0.0017664805487348494
0001.VIB.sgy
```

A file whose reference holds no sweep prints `nan +- nan`: it has no trigger to find, and time zero
in the SEG-Y file is then the first frame.

For a whole day's folder, copy the program in
[A whole day's folder](docs/guide/many-files.md#a-whole-days-folder): it never replaces a file,
counts what it wrote and refused, and exits with 0 only when nothing was refused.

## Documentation

[docs/index.md](docs/index.md) says which page to read for each task, for people and for coding
agents. To build, test or change the library itself, read
[Developing](docs/architecture.md#developing); a container with everything it needs is in
[contrib/devcontainer/README.md](contrib/devcontainer/README.md).

## Licence

[MIT](LICENSE)
