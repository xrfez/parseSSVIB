## The default output of the writers does not change: the files written for several
## synthetic shots (SEG-Y Rev 1 and Rev 2, SEG-D, several channel choices) are the same
## bytes as those the first release of the writers wrote. Each file is held as its length
## and a 64-bit FNV-1a hash of its bytes, taken from the writers before `traceOrder` existed.
## The SEG-D rows were taken again with parseSEG 0.28.0, which leaves out a 32-byte Timestamp
## block for each trace; the SEG-Y rows are still those of the first release.
##
## The text header names the package's version, which is not the first release's: before
## a SEG-Y file is hashed, its version card is put back to the first release's text
## (0.1.0), so the table needs no new hashes at a release. Seen to fail: with that step
## left out, the SEG-Y rows differ. Seen to fail: with words added after the version on the
## card ("written by parseSSVIB 0.1.2 extra words" in toseg.nim), the blank check fails.
##
## Seen to fail: with the order of the default plan changed (cycle values before the
## channels), the hashes differ.
##
## `-d:printGolden` prints the table instead of checking it.

import std/[os, strutils]
import parseSEG
import parseSSVIB
import vibsynth

const
  NimbleText = staticRead(currentSourcePath().parentDir.parentDir / "parseSSVIB.nimble")
  FirstRelease = "0.1.0"

proc fnv(data: string): uint64 =
  result = 14695981039346656037'u64
  for c in data:
    result = (result xor uint64(ord(c))) * 1099511628211'u64

proc nimbleVersion(): string =
  ## The version `parseSSVIB.nimble` names.
  for line in NimbleText.splitLines:
    if line.startsWith("version"):
      return line.split('"')[1]
  doAssert false, "no version in parseSSVIB.nimble"

proc ebcdic(text: string): string =
  ## `text` as the bytes of a SEG-Y textual header in EBCDIC, the writers' default.
  for b in encodeText(text, teEbcdic):
    result.add char(b)

proc firstRelease(data: string): string =
  ## `data`, a SEG-Y file, with its version card put back to the first release's text:
  ## 0.1.0, the card padded with blanks to its length. Words after the version on the same
  ## card must be blanks too, or they would be replaced without being hashed.
  let plain = "written by parseSSVIB " & nimbleVersion()
  let now = ebcdic(plain)
  let at = data.find(now)
  doAssert at >= 0, "no version card '" & plain & "' in the file"
  let cardEnd = (at div 80 + 1) * 80
  let blank = ebcdic(" ")[0]
  doAssert data[at + now.len ..< cardEnd].allCharsInSet({blank}),
    "text after '" & plain & "' on its card"
  let card =
    ebcdic("written by parseSSVIB " & FirstRelease).alignLeft(cardEnd - at, blank)
  result = data[0 ..< at] & card & data[cardEnd .. ^1]

type Case = tuple[name: string, vib: VibWriteOptions, segd: bool, major: uint8]

proc shots(): seq[VibShot] =
  result = @[]
  for syn in [
    SynthVib(preTrigger: 40.25, afterTrigger: 260, taperFrames: 20),
    SynthVib(preTrigger: 600.37, afterTrigger: 700, startHz: 8.0, rateHzPerS: 12.0),
    SynthVib(preTrigger: 12.5, afterTrigger: 90, tailBytes: 0, amplitude: 9000),
  ]:
    var s = parseVib(synthVib(syn))
    s.triggerFrame = syn.preTrigger
    s.triggerSource = tsGiven
    result.add s

proc cases(): seq[Case] =
  result = @[]
  for (segd, major) in [(false, 2'u8), (false, 1'u8), (true, 2'u8)]:
    let kind = (if segd: "segd" else: "segy" & $major)
    result.add (kind & " default", VibWriteOptions(), segd, major)
    result.add (
      kind & " cycle+both",
      VibWriteOptions(cycleValues: true, groundForce: {vsA, vsB}),
      segd,
      major,
    )
    result.add (
      kind & " primaryA",
      VibWriteOptions(primary: vsA, groundForce: {vsA, vsB}),
      segd,
      major,
    )
    result.add (
      kind & " subset",
      VibWriteOptions(
        channels: {vcReference, vcMassB, vcBaseplateB, vcDrive}, groundForce: {}
      ),
      segd,
      major,
    )
    result.add (
      kind & " record axis",
      VibWriteOptions(timeAxis: vaRecord, removeMean: true),
      segd,
      major,
    )

const golden = [
  ("segy2 default shot 0", 23640, 6813297215970912801'u64),
  ("segy2 cycle+both shot 0", 28692, 4773115360187923045'u64),
  ("segy2 primaryA shot 0", 25324, 10377809134356948785'u64),
  ("segy2 subset shot 0", 13536, 14674500851477580081'u64),
  ("segy2 record axis shot 0", 23640, 4170449075350596990'u64),
  ("segy1 default shot 0", 18040, 5179693590917082162'u64),
  ("segy1 cycle+both shot 0", 22372, 14591779942064621990'u64),
  ("segy1 primaryA shot 0", 19484, 2814975607575970830'u64),
  ("segy1 subset shot 0", 9376, 13538269902556693770'u64),
  ("segy1 record axis shot 0", 18040, 10774226263085368089'u64),
  ("segd default shot 0", 13392, 4280575400177908740'u64),
  ("segd cycle+both shot 0", 17160, 14197565911300004260'u64),
  ("segd primaryA shot 0", 14648, 17800579250345454490'u64),
  ("segd subset shot 0", 5568, 10919907077036401377'u64),
  ("segd record axis shot 0", 13392, 15883265575657596592'u64),
  ("segy2 default shot 1", 63640, 12519962357537522639'u64),
  ("segy2 cycle+both shot 1", 80692, 4130647036059895952'u64),
  ("segy2 primaryA shot 1", 69324, 13897954697444011020'u64),
  ("segy2 subset shot 1", 29536, 15323570399393145437'u64),
  ("segy2 record axis shot 1", 63640, 12095082964976818589'u64),
  ("segy1 default shot 1", 58040, 13837162160489645392'u64),
  ("segy1 cycle+both shot 1", 74372, 14064525244358334763'u64),
  ("segy1 primaryA shot 1", 63484, 1560790882194428171'u64),
  ("segy1 subset shot 1", 25376, 9321173214010457826'u64),
  ("segy1 record axis shot 1", 58040, 1624183926545717694'u64),
  ("segd default shot 1", 53392, 14616023694889774712'u64),
  ("segd cycle+both shot 1", 69160, 7818617900677807853'u64),
  ("segd primaryA shot 1", 58648, 4412908349813870971'u64),
  ("segd subset shot 1", 21568, 1798129069841016192'u64),
  ("segd record axis shot 1", 53392, 15814946913469045069'u64),
  ("segy2 default shot 2", 15720, 12813096772948813577'u64),
  ("segy2 cycle+both shot 2", 18396, 8089549183707560030'u64),
  ("segy2 primaryA shot 2", 16612, 7876331024410956710'u64),
  ("segy2 subset shot 2", 10368, 12320219046618013367'u64),
  ("segy2 record axis shot 2", 15720, 16175030142445757944'u64),
  ("segy1 default shot 2", 10120, 26866021460598914'u64),
  ("segy1 cycle+both shot 2", 12076, 11048990940315030741'u64),
  ("segy1 primaryA shot 2", 10772, 17381728809542818561'u64),
  ("segy1 subset shot 2", 6208, 8549630052364794964'u64),
  ("segy1 record axis shot 2", 10120, 14266750560688508479'u64),
  ("segd default shot 2", 5472, 1107533565476900203'u64),
  ("segd cycle+both shot 2", 6864, 2860394294259933153'u64),
  ("segd primaryA shot 2", 5936, 14944023906315106095'u64),
  ("segd subset shot 2", 2400, 7965178444632158983'u64),
  ("segd record axis shot 2", 5472, 7071416166422567713'u64),
]

proc main*() =
  let dir = getTempDir() / ("ssvib-tgolden-" & $getCurrentProcessId())
  createDir(dir)
  defer:
    removeDir(dir)
  var rows: seq[(string, int, uint64)] = @[]
  var k = 0
  for si, s in shots():
    for c in cases():
      let p = dir / "g.out"
      var vib = c.vib
      vib.vendorLayout = false # the hashes pin the traces of the first release
      if c.segd:
        s.writeSegd(p, vib)
      else:
        s.writeSegy(
          p, SegyOutputOptions(revision: SegyRevision(major: c.major, minor: 0)), vib
        )
      let data =
        if c.segd:
          readFile(p)
        else:
          firstRelease(readFile(p))
      rows.add (c.name & " shot " & $si, data.len, fnv(data))
  when defined(printGolden):
    for r in rows:
      echo "  (", r[0].escape, ", ", r[1], ", ", r[2], "'u64),"
  else:
    doAssert rows.len == golden.len, $(rows.len, golden.len)
    for i, r in rows:
      doAssert r == golden[i], "output changed: " & r[0] & " " & $r[1] & " " & $r[2]

when isMainModule:
  main()
