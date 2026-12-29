# parseSSVIB

Reads the `.vib` signature files a vibrator controller writes for each sweep, finds the trigger
in them, and writes them as SEG-Y or SEG-D. A Nim library, built on
[parseSEG](https://github.com/xrfez/parseSEG).
It runs on Linux and Windows. It does not read `.dat` files.

- **Nothing is guessed in silence.** The file does not say its sample interval, its trigger or
  what a count is worth. Each is [a choice you can make](docs/limits.md#what-the-file-does-not-say),
  with its default stated.
- **Samples and signs exactly as recorded.** No option flips or aligns a polarity, so a QC can
  check it.
- **The trigger, with its uncertainty.** It is estimated from the reference to a fraction of a
  frame, and `triggerSource` says whether it was estimated, given or not found.
- **Every header value goes along.** By default the weights, calibrations, trigger and
  options are kept [inside the SEG file](docs/guide/write-segy-segd.md#the-shot-block), readable
  by field name.
- **A damaged file is refused in words,** such as "the file ends 1 bytes into a frame: a copy
  cut short".

**Measured:** 2143 files a second decoded, 1848 with the trigger fit: `nim bench` on GitHub's
Linux runner, 2026-12-25. Those are synthetic files (12 s records, one in eight 4 s), already in
the system's cache.
[Measure your own](docs/guide/many-files.md#how-fast-it-is).

## Install

[Atlas](https://github.com/nim-lang/atlas) comes with Nim. parseSSVIB needs Nim 2.4 or later
and parseSEG 0.28.0 or later. In an empty folder:

```sh
mkdir vibwork
cd vibwork
atlas init
atlas use https://github.com/xrfez/parseSSVIB
cat > hello.nim << 'EOF'
import parseSSVIB
echo "installed ", VibHeaderBytes
EOF
nim c -r hello.nim
```

It prints `installed 47`. Twelve packages arrive in `deps/` (parseSEG and what it needs), for
writing SEG, and `nim.cfg` gets their paths. Decoding alone,
`import parseSSVIB/[decode, types]`, uses the standard library only
([tests/timports.nim](tests/timports.nim) checks it).

Nimble does not work with parseSEG 0.33.0: `leapseconds.nim(380, 35) Error: cannot open file: ../../../data/leapseconds.nif`.

## Example

```nim
import std/os
import parseSSVIB

for path in commandLineParams():
  let shot = readVib(path)
  echo shot.start, ", ", shot.len, " frames"
  echo "trigger at frame ", shot.triggerFrame, " +- ", shot.triggerSigmaFrames
  echo shot.writeSegyTo("out", serial = 42) # t = 0 at the trigger; fails if the file exists
```

Run with a synthetic file, it prints:

```text
2001-02-03T04:05:06.000000Z, 6601 frames
trigger at frame 600.372810846889 +- 0.0017664805487348494
out/0042_20010203T040506Z_vib.sgy
```

## Documentation

[docs/index.md](docs/index.md) says which page to read for each task, for people and for coding
agents.

## Developing

Fill `deps/` with `atlas rep atlas.lock` (Atlas comes with Nim). It also puts back the lock's copies
of nim.cfg and the nimble file: record your own changes to them first with `nim r tools/deps.nim regen`,
and a new library with `atlas use`, then `atlas pin`. To build and test in a
container, with nothing installed but Docker or an editor that supports dev containers, see
[contrib/devcontainer/README.md](contrib/devcontainer/README.md).

```sh
nim test            # every tests/t*.nim, several at a time (debug)
nim test tunits     # one file, or several names
nim testRelease     # the same in -d:release and -d:danger; takes names too
nim asan            # the same under AddressSanitizer (Linux, clang); takes names too
nim bench           # decoder speed on synthetic files
nim docs            # API docs into htmldocs/
nim apidoc          # docs/api.md from the doc comments
nim fmt             # format every Nim file with nph
nim depsCheck       # do deps/, nim.cfg and atlas.lock agree?
```

Options come only after a name: `nim test tunits --once`. The header of
[tests/tester.nim](tests/tester.nim) lists them, and says how to give one for every file.

[docs/architecture.md](docs/architecture.md) says how the code is laid out.

## Licence

[MIT](LICENSE)
