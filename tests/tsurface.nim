## The public names of the writers' side, as a caller reaches them: by `import parseSSVIB`
## (plain, `parseSSVIB.X` and `toseg.X`) and by importing `parseSSVIB/toseg` itself. Each
## one is there, with its overloads, enum values, fields and defaults; the helpers that
## choose and scale the traces and those that lay out the shot block are not.
##
## Seen to fail: with `recordOf` exported from `toseg.nim`, `helpersHidden` names it, and
## with `traceplan` exported whole it names `TraceKind`; with
## `segyGroundForceCode` no longer exported, `namesPublic` names it. With `shotblock`
## exported whole, `helpersHidden` names `checkBlockFields`; with `VibShotMagic` left out
## of the list, `namesPublic` names it. With the diagnostics type still private,
## `namesPublic` cannot find `VibDiagnosticsError`.
## Without the time additions, `timeNamesPublic` fails to find the new API.
## Without the frame additions, `frameNamesPublic` and `givenFrameHeader` cannot
## use the new API. Without the setter's `tsGiven` assignment, the header assertion fails.

import std/[os, strutils, tempfiles]
from parseSEG import close, openSeismic, textHeader
import parseSSVIB
from parseSSVIB/decode import nil
from parseSSVIB/types import nil
from parseSSVIB/toseg as direct import nil
import vibsynth

template eachWay(name, check: untyped) =
  ## `check` of `name` as each kind of import spells it.
  check(name)
  check(parseSSVIB.name)
  check(toseg.name)
  check(direct.name)

template public(name: untyped) =
  doAssert declared(name), astToStr(name) & " is not public"

template hidden(name: untyped) =
  doAssert not declared(name), astToStr(name) & " is public"

proc main*() =
  block timeNamesPublic:
    public(toTime)
    public(toVibTime)
    public(inTriggerWindow)
    public(parseSSVIB.toTime)
    public(parseSSVIB.toVibTime)
    public(parseSSVIB.inTriggerWindow)
    public(decode.toTime)
    public(decode.toVibTime)
    public(decode.inTriggerWindow)
    let t = VibTime(year: 2001, month: 1, day: 1)
    doAssert compiles(types.`<`(t, t)) and compiles(types.`<=`(t, t))
    doAssert compiles(parseSSVIB.`<`(t, t)) and compiles(parseSSVIB.`<=`(t, t))

  block frameNamesPublic:
    public(hasTrigger)
    public(setTriggerFrame)
    public(parseSSVIB.hasTrigger)
    public(parseSSVIB.setTriggerFrame)
    public(decode.hasTrigger)
    public(decode.setTriggerFrame)

  block givenFrameHeader:
    var s = parseVib(synthVib(SynthVib(afterTrigger: 20)), findTrigger = false)
    s.setTriggerFrame(40.25)
    let dir = createTempDir("ssvib-tsurface-", "")
    defer:
      removeDir(dir)
    let path = dir / "frame.sgy"
    s.writeSegy(path, vib = VibWriteOptions(channels: {vcReference}, groundForce: {}))
    var f = openSeismic(path)
    defer:
      f.close()
    doAssert "trigger frame 40.250 given by the caller" in f.textHeader
    doAssert "date/time is the second the recording began" in f.textHeader

  block namesPublic:
    eachWay(VibDiagnosticsError, public)
    eachWay(VibShotCardText, public)
    eachWay(VibShotBlockBytes, public)
    eachWay(VibShotMagic, public)
    eachWay(VibUnits, public)
    eachWay(VibTraceOrder, public)
    eachWay(VibTimeAxis, public)
    eachWay(VibWriteOptions, public)
    eachWay(segyTraceCode, public)
    eachWay(segyGroundForceCode, public)
    eachWay(segdChannelType, public)
    eachWay(toTraceKeys, public)
    eachWay(shotBlock, public)
    eachWay(withVibShotCard, public)
    eachWay(textCards, public)
    eachWay(addShotBlock, public)
    eachWay(writeSegyTraces, public)
    eachWay(writeSegdTraces, public)
    eachWay(writeSegy, public)
    eachWay(writeSegd, public)
    eachWay(writeSegyTo, public)
    eachWay(writeSegdTo, public)

  block errorTypes:
    static:
      doAssert VibError is ValueError
      doAssert VibFormatError is VibError
      doAssert VibIncompleteError is VibFormatError
      doAssert VibWriteError is VibError
      doAssert VibDiagnosticsError is IOError

  block enumValuesPublic:
    eachWay(vuCounts, public)
    eachWay(vuPhysical, public)
    eachWay(voFile, public)
    eachWay(voForces, public)
    eachWay(vaTrigger, public)
    eachWay(vaRecord, public)

  block bothTraceCodes:
    # one for a channel, one for a per-cycle value
    doAssert segyTraceCode(vcReference) == 21
    doAssert segyTraceCode(low(VibCycleValue)) == 265
    doAssert toseg.segyTraceCode(vcReference) == 21
    doAssert toseg.segyTraceCode(low(VibCycleValue)) == 265

  block optionFields:
    # every field but `segdReference`, whose type is parseSEG's, with its default
    let written = VibWriteOptions(
      units: vuCounts,
      scale: VibScale(),
      force: true,
      channels: {low(VibChannel) .. high(VibChannel)},
      cycleValues: false,
      groundForce: {vsB},
      primary: vsB,
      timeAxis: vaTrigger,
      traceOrder: voFile,
      removeMean: false,
      record: -1,
      controllerSerial: -1,
      externalConverter: false,
      converterCut: -1,
      vendorLayout: true,
      datFileNumber: -1,
    )
    let default = VibWriteOptions()
    doAssert $written == $default
    doAssert default.segdReference == segdChannelType(vcReference)

  block helpersHidden:
    eachWay(CodeReference, hidden)
    eachWay(CodeBaseplate, hidden)
    eachWay(CodeMass, hidden)
    eachWay(CodeGroundForce, hidden)
    eachWay(CodeOtherBase, hidden)
    eachWay(CodeGroundForceOther, hidden)
    eachWay(ConverterCodes, hidden)
    eachWay(TraceKind, hidden)
    eachWay(tkChannel, hidden)
    eachWay(TracePlan, hidden)
    eachWay(OutTrace, hidden)
    eachWay(fail, hidden)
    eachWay(recordOf, hidden)
    eachWay(originFrame, hidden)
    eachWay(ClockTime, hidden)
    eachWay(headerClock, hidden)
    eachWay(statusOf, hidden)
    eachWay(meanOf, hidden)
    eachWay(plan, hidden)
    eachWay(TraceUnit, hidden)
    eachWay(tuCounts, hidden)
    eachWay(unitOf, hidden)
    eachWay(columnsOf, hidden)
    eachWay(Factors, hidden)
    eachWay(factorsOf, hidden)
    eachWay(outTraces, hidden)
    eachWay(ShotLayoutVersion, hidden)
    eachWay(MaxTableTraces, hidden)
    eachWay(TableAt, hidden)
    eachWay(TableEntryBytes, hidden)
    eachWay(HeaderAt, hidden)
    eachWay(WhyAt, hidden)
    eachWay(WhyBytes, hidden)
    eachWay(None32, hidden)
    eachWay(incompleteWords, hidden)
    eachWay(checkBlockFields, hidden)
    eachWay(putBe, hidden)
    eachWay(putFloat, hidden)
    eachWay(putId, hidden)
    eachWay(buildBlock, hidden)

when isMainModule:
  main()
