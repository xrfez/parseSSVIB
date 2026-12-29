## Writes what tests/interop/read.py opens with segyio and ObsPy: one synthetic shot in five
## SEG-Y forms, plus the nine channels and computed ground force as raw float32
## (`ch0.f32` to `ch9.f32`). The files use the machine's byte order. The reader
## expects little-endian data. CI's `interop` job runs both scripts.
##
## Run the same check from the checkout.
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

proc writeChannel(path: string, samples: openArray[float32]) =
  let
    bytes = samples.len * sizeof(float32)
    file = open(path, fmWrite)
  doAssert file.writeBuffer(addr samples[0], bytes) == bytes, "short write"
  file.close()

proc writeChannels(s: VibShot, folder: string) =
  for c in VibChannel:
    writeChannel(folder / ("ch" & $ord(c) & ".f32"), s.samples(c))
  writeChannel(folder / "ch9.f32", s.groundForce(vsB))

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
