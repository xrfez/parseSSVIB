## Writes what tests/interop/read.py opens with segyio and ObsPy: one synthetic shot in five
## SEG-Y forms, and its nine channels as raw float32 (`ch0.f32` to `ch8.f32`, in the
## machine's byte order; read.py takes them as little-endian). It is no test of `nim test`:
## CI's job `interop` runs both. By hand, from the checkout:
##
##   nim c -r tests/interop/make.nim <folder>
##   python3 -m venv <venv>
##   <venv>/bin/pip install -r tests/interop/requirements.txt
##   <venv>/bin/python tests/interop/read.py <folder>

import std/os
import parseSEG, parseSSVIB
import ../vibsynth

proc writeForms(s: VibShot, folder: string) =
  let
    rev1 = SegyOutputOptions(revision: SegyRevision(major: 1, minor: 0))
    rev0 = SegyOutputOptions(revision: SegyRevision(major: 0, minor: 0))
    noBlock = VibWriteOptions(vendorLayout: false)
  s.writeSegy(folder / "default.sgy")
  s.writeSegy(folder / "default_plain.sgy", vib = noBlock)
  s.writeSegy(folder / "rev1_block.sgy", rev1)
  s.writeSegy(folder / "rev1_plain.sgy", rev1, noBlock)
  s.writeSegy(folder / "rev0_plain.sgy", rev0, noBlock)

proc writeChannels(s: VibShot, folder: string) =
  for c in VibChannel:
    let
      samples = s.samples(c)
      bytes = samples.len * sizeof(float32)
      file = open(folder / ("ch" & $ord(c) & ".f32"), fmWrite)
    doAssert file.writeBuffer(addr samples[0], bytes) == bytes, "short write"
    file.close()

proc main() =
  if paramCount() != 1:
    quit "usage: make <folder>"
  let
    folder = paramStr(1)
    shot = parseVib(synthVib(SynthVib()))
  createDir(folder)
  writeForms(shot, folder)
  writeChannels(shot, folder)

main()
