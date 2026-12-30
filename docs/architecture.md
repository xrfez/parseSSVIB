# parseSSVIB: architecture

How the code is laid out and why, and how to build and test it. Keep it true: change it in the same
commit as the code.

## Modules

| Module | What it does |
|---|---|
| `src/parseSSVIB.nim` | the entry module: exports the five below it, and nothing of its own |
| `src/parseSSVIB/types.nim` | channels, header, shot, errors |
| `src/parseSSVIB/sweep.nim` | the sweep fit that estimates the trigger; the test for a stopped recording |
| `src/parseSSVIB/decode.nim` | bytes to a shot; the file readers; times and file names |
| `src/parseSSVIB/units.nim` | counts to physical values; the computed ground force |
| `src/parseSSVIB/toseg.nim` | the SEG-Y and SEG-D writers |
| `src/parseSSVIB/traceplan.nim` | a part of `toseg`: the options, and the choice, codes and scaling of the traces |
| `src/parseSSVIB/shotblock.nim` | a part of `toseg`: the bytes of the shot block |

`traceplan` and `shotblock` are not for callers. `toseg` exports their public names one by one.

Beside `src/`: `vendormaps/` describes the shot block to parseSEG, `bench/` measures the decoder,
`tools/deps.nim` checks the dependencies against `atlas.lock`, and `tools/apidoc.nim` writes
`docs/api.md` from the doc comments (`nim apidoc`).

## Layers and import rules

- `types`, `sweep`, `decode` and `units` need the standard library only. A program that only
  decodes can import them (`import parseSSVIB/[decode, types]`) and builds without parseSEG.
- parseSEG is imported by the SEG side only: `toseg` and `traceplan`. `shotblock` may, and does
  not need to.
- `traceplan` and `shotblock` are imported by the SEG side only; `toseg` by the entry module only;
  the entry module by nobody in the package.

`tests/timports.nim` enforces all of it, and compiles the four decoder modules with nothing but
`src/` on the path.

## How a file is decoded

`readVib` and `readVibInto` read the file into a buffer and call `decodeInto`. That checks in this
order: the interval, the size, `VIB` and the kind, the header's length, the date, and that there
is a frame. Only then does it size the channels, from the number of bytes and never from a number
in the file. It copies the columns, tests whether the record ends inside the sweep, and fits the
sweep. `readVibInfo` makes the same checks on 47 bytes and the file's size.

## How a file is written

`writeSegy` and `writeSegd` check the shot and the options first (`checkOptions`), so that
their own refusals come before a file is opened. `plan` lists the traces in order with their codes.
`factorsOf` says how the counts of each become samples, and `outTraces` makes them. The shot block
is built from the same plan and the same factors, so its table cannot disagree with the traces.
parseSEG's writer does the rest. What it refuses comes back as a `VibWriteError`.

## Threads and data ownership

parseSSVIB has no shared mutable state. Its readers, and `writeSegy`, `writeSegd`,
`writeSegyTo` and `writeSegdTo`, can be called from a `{.thread.}` proc as they are. Several
threads may read one `VibShot` at a time, as long as none changes it; each thread keeps its own
buffer and its own open writer. A parseSEG writer that a caller opens in a
thread needs [two casts for now](guide/many-files.md#several-threads). For independent writes, give each
writer a distinct output path. By default `writeSegyTo` and `writeSegdTo` claim the name
exclusively, so only one thread or process can take it.

## Developing

Fill `deps/` with `atlas rep atlas.lock` (Atlas comes with Nim). It also puts back the lock's copies
of nim.cfg and the nimble file: record your own changes to them first with
`nim r tools/deps.nim regen`. Add a library with `atlas use`, then `atlas pin`. `atlas use` solves
the whole graph again and may move other libraries: read `git diff atlas.lock` before you commit.
To build and test in a container, with nothing installed but Docker or an editor that supports dev
containers, see [contrib/devcontainer/README.md](../contrib/devcontainer/README.md).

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
[tests/tester.nim](../tests/tester.nim) lists them, and says how to give one for every file.

## Tests

The tests write their `.vib` files themselves, with `tests/vibsynth.nim` and made-up numbers: the
library reads this format and does not write it. Each `tests/t*.nim` is a program of its own, and
its header says what was broken to see it fail.

`tests/tester.nim` compiles and runs them all or those named, several at a time, each with a
temporary folder of its own. It tries a file that fails once more and reports it as FLAKY when it
then passes, which only `--once`, as CI runs it, counts as a failure.

The guards:

| Test | What it holds |
|---|---|
| `timports.nim` | the import rules above |
| `tsurface.nim` | the public names of the writers' side, and that its helpers stay hidden |
| `tgolden.nim` | the default output of the writers, byte for byte |
| `tvendor.nim` | the shot block's layout against the two maps in `vendormaps/` |
| `tfuzz.nim` | hostile input raises nothing but `VibFormatError` |
| `tformat.nim` | every Nim file is formatted as `nim fmt` leaves it |
| `tpages.nim` | the README and the pages of `docs/`: links, whole examples that compile and run, and `api.md` as `nim apidoc` writes it |
| `tdeps.nim` | `tools/deps.nim`: `check` finds a lock that does not match the requirements, `nim.cfg` or `deps/`; `regen` keeps the project's own lines of `nim.cfg`; nothing else is a command |
| `tcontainer.nim` | `contrib/devcontainer` keeps up with CI, and the README links to it |
| `tfuzzreplay.nim` | the fuzz target compiles and runs on its synthetic inputs |
| `tfuzztargets.nim` | each fuzz target passes `nim check` in every build its header tells of |
| `ttester.nim` | what one run of the test runner does: verdicts, options, temporary folders, logs |
| `ttesterpairs.nim` | runs of it side by side, in one checkout or two, keep out of each other's files |
| `ttesterprocs.nim` | how it starts, stops and kills processes (not on Windows) |
| `ttasks.nim` | `nim test`, `nim testRelease` and `nim asan` pass names, options and exit codes on |

`tests/fuzz/fuzzparse.nim` is a libFuzzer target for `parseVib`; its header says how to build it.
`tests/tfuzzreplay.nim` runs it without libFuzzer.
`.github/workflows/weekly.yml` runs it for 55 minutes every Sunday night, and all tests under
AddressSanitizer. A push that changes pages alone runs `tpages.nim`, by `pages.yml` beside it.

`tests/interop/`, which only CI's job `interop` runs, opens written SEG-Y with segyio and ObsPy.
CI's `install` job runs the README's install commands and example from an empty folder on Linux and Windows.

## Dependencies

`atlas.lock` pins them, and `atlas rep atlas.lock` fetches them into `deps/` (Atlas comes with Nim;
`atlas use` and `atlas pin` add one). `nim depsCheck` compares `deps/`, `nim.cfg` and the lock. It
also wants every `requires`, the locked packages' own included, in the lock, and every lock entry
required. After a change to the nimble file, or to `nim.cfg` outside its Atlas section, `nim r tools/deps.nim
regen` renews the lock's copies of both; the section itself is written anew from the lock. The header of `tools/deps.nim` says how to leave out what is never built.
