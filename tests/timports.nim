## The package must be able to live in a repository of its own, and its decoder must
## need only the standard library: every module under `src/` imports only `std/...`
## and its own modules; parseSEG only on the SEG side, which is `toseg.nim` and the
## modules it is made of (`tosegParts`); those only from each other and `toseg.nim`;
## `toseg.nim` only from the umbrella module `parseSSVIB.nim`; the umbrella module itself
## from nowhere in the package. Names are compared without regard to case: where the
## file system ignores it (Windows), `./TracePlan` is `traceplan.nim`.
##
## Seen to fail: with `import ../ui/imgui/app` planted in `decode.nim`, `packageImports`
## names it.
## Also seen to fail: with `import std/math; import parseSEG` planted in `units.nim`,
## `packageImports` and `decoderStandalone` name it.
## Also seen to fail, each: with `traceplan.nim` not among
## `tosegParts`, its import of parseSEG is refused; with the rule about who may import the
## parts left out, `decode.nim` gets away with `import ./traceplan`; with that rule
## for every module, `toseg.nim` may not import it; with the umbrella module excepted from
## it, `parseSSVIB.nim` gets away with `import parseSSVIB/traceplan`; with names not cut at
## ` except `, `decode.nim` gets away with `import ./traceplan except plan`; with names
## compared as written, it gets away with `import ./TracePlan`; with the rule about
## `toseg` widened to the parts, `traceplan.nim` gets away with `import ./toseg`; with
## `shotblock.nim` not among `tosegParts`, its import of `traceplan` is refused; with
## `import ./shotblock` planted in `units.nim`, `packageImports` names it.
## Also seen to fail, each: with the names cut at ` import ` and ` except ` as written, a
## `from ./traceplan import` or `import ./traceplan except` that ends its line at the
## keyword passes, and a wrapped `from parseSEG import` in `toseg.nim` is refused; with
## the `.nim` of a name not dropped, `import "./traceplan.nim"` and `import "./toseg.nim"`
## pass.

import std/[os, osproc, strutils, sequtils]

const
  srcDir = currentSourcePath().parentDir.parentDir / "src"
  segModule = "toseg.nim" ## the writers: imports parseSEG and its own parts
  tosegParts = ["traceplan.nim", "shotblock.nim"]
    ## the modules `toseg` is made of: they may import parseSEG as well
  umbrella = "parseSSVIB.nim" ## the one module that may import `toseg`

proc startsStatement(s: string): bool =
  s.startsWith("import ") or s.startsWith("from ") or s.startsWith("include ") or
    s in ["import", "include"]

proc statements(text: string): seq[string] =
  ## The import, from and include statements of `text`, each on one line, with
  ## bracketed and comma-continued lists joined. A line is cut at `;`, and a statement
  ## after a `:` (`when defined(x): import y`) counts as well.
  var open = ""
  for raw in text.splitLines:
    for piece in raw.split('#')[0].split(';'):
      var part = piece.strip
      if open.len == 0:
        for _ in 0 .. 2: # `when a: when b: import c`
          if not part.startsStatement and ':' in part:
            part = part[part.find(':') + 1 .. ^1].strip
      if open.len > 0:
        open.add " " & part
      elif part.startsStatement:
        open = part
      if open.len > 0 and open.count('[') <= open.count(']') and not open.endsWith(",") and
          open != "import" and open != "include":
        result.add open
        open = ""

proc plain(item: string): string =
  ## A module name as written, without quotes and without ` as name`.
  item.strip.replace("\"", "").split(" as ")[0].strip

proc moduleNames(text: string): seq[string] =
  ## Every module `text` imports, with `prefix/[a, b]` expanded to `prefix/a`,
  ## `prefix/b`. A `from m import x` names `m`, and so does `import m except x, y`.
  for st in statements(text):
    var body = st.split(' ', 1)[1]
    # a wrapped statement ends at its keyword, so the cut needs the space after it
    if st.startsWith("from "):
      body = (body & " ").split(" import ")[0]
    else:
      body = (body & " ").split(" except ")[0]
    var depth = 0
    var item = ""
    var items: seq[string] = @[]
    for c in body:
      if c == '[':
        inc depth
      elif c == ']':
        dec depth
      if c == ',' and depth == 0:
        items.add item
        item = ""
      else:
        item.add c
    items.add item
    for it in items:
      let one = it.strip.replace("\"", "")
      let open = one.find('[')
      if open < 0:
        if plain(one).len > 0:
          result.add plain(one)
      else:
        let prefix = one[0 ..< open]
        for inner in one[open + 1 ..< one.rfind(']')].split(','):
          if plain(inner).len > 0:
            result.add prefix & plain(inner)

proc problems(file, text: string): seq[string] =
  ## The imports of module `file` (a file name) that the package's rules forbid.
  let segSide = file == segModule or file in tosegParts
  for imp in moduleNames(text):
    let name = imp.replace('\\', '/')
    var base = name.toLowerAscii.split('/')[^1]
    base.removeSuffix(".nim") # `import "./toseg.nim"` names the module toseg
    let own = name.startsWith("parseSSVIB/") or name.startsWith("./")
    let seg = name == "parseSEG" or name.startsWith("parseSEG/")
    var ok = own or name.startsWith("std/") or (seg and segSide)
    if ".." in name.split('/'): # a path that climbs out of the package's folders
      ok = false
    if base == "toseg" and file != umbrella:
      ok = false
    if base & ".nim" in tosegParts and not segSide:
      ok = false
    if base == "parsessvib":
      ok = false
    if not ok:
      result.add file & " imports " & imp

proc main*() =
  block packageImports:
    var found: seq[string] = @[]
    var count = 0
    for file in walkDirRec(srcDir):
      if file.endsWith(".nim"):
        inc count
        found.add problems(file.extractFilename, readFile(file))
    doAssert count >= 5, "the modules are not where this test looks"
    doAssert found.len == 0, "import rule broken:\n  " & found.join("\n  ")

  block checkerCatchesViolations:
    let bad =
      "import std/[os, strutils]\nimport ../ui/imgui/app, parseSEG/model/keytypes\n" &
      "import\n  ./types,\n  strutils,\n  imguin/cimgui\nfrom ../x import y\n"
    let found = problems("decode.nim", bad)
    doAssert found.len == 5, $found # ../ui, parseSEG here, strutils, imguin, ../x
    doAssert found.anyIt("parseSEG/model/keytypes" in it) and
      found.anyIt("strutils" in it)
    # parseSEG is for the SEG side only; std groups and own modules are fine
    doAssert problems(
      "toseg.nim",
      "import std/[math, strutils]\nimport parseSEG\n" &
        "import ./[decode, types], parseSSVIB/types\n",
    ).len == 0
    doAssert problems("decode.nim", "import parseSEG\n").len == 1
    doAssert problems("decode.nim", "from parseSEG/model/keytypes import TraceKeys\n").len ==
      1
    # toseg is imported by the umbrella module only
    doAssert problems("types.nim", "import ./toseg\n").len == 1
    doAssert problems("decode.nim", "import parseSSVIB/toseg\n").len == 1
    doAssert problems("decode.nim", "import ./[types, toseg]\n").len == 1
    doAssert problems(
      "parseSSVIB.nim",
      "import parseSSVIB/[types, sweep, decode, units, toseg]\n" & "export types\n",
    ).len == 0
    # a part of toseg imports parseSEG, and only the SEG side imports it
    doAssert problems(
      "traceplan.nim",
      "import std/math\nimport parseSEG\nimport ./[decode, types, units]\n",
    ).len == 0
    doAssert problems(
      "shotblock.nim", "import std/strutils\nimport ./[decode, traceplan, types]\n"
    ).len == 0
    doAssert problems("toseg.nim", "import ./[decode, shotblock, traceplan]\n").len == 0
    for file in ["types.nim", "sweep.nim", "decode.nim", "units.nim", umbrella]:
      for planted in [
        "import ./traceplan", "import parseSSVIB/traceplan",
        "import ./[types, traceplan as tp]", "from ./traceplan import plan",
        "import ./shotblock", "from ./shotblock import buildBlock",
        "import ./traceplan except plan", "import ./traceplan except plan, unitOf",
        "import ./TracePlan", "import parseSSVIB/[types, ShotBlock]",
      ]:
        doAssert problems(file, planted & "\n").len == 1, file & ": " & planted
    doAssert problems("traceplan.nim", "import ./toseg\n").len == 1
    doAssert problems("shotblock.nim", "import ./toseg\n").len == 1
    # the umbrella module is imported by none of them
    doAssert problems("decode.nim", "import parseSSVIB\n").len == 1
    doAssert problems("decode.nim", "include ../parseSSVIB\n").len == 1
    # other capitals or an `except` hide neither it nor toseg
    for planted in [
      "import ./ToSeg", "import ./toseg except writeSegy", "import ParseSSVIB",
      "import ./parsessvib",
    ]:
      doAssert problems("decode.nim", planted & "\n").len == 1, planted
    doAssert problems("decode.nim", "import std/strutils except strip, split\n").len == 0
    # a wrapped statement ends at its keyword; a quoted path may carry its extension
    doAssert problems("decode.nim", "from ./traceplan import\n  plan,\n  unitOf\n").len ==
      1
    doAssert problems("decode.nim", "import ./traceplan except\n  plan\n").len == 1
    doAssert problems("toseg.nim", "from parseSEG import\n  model,\n  keys\n").len == 0
    doAssert problems("decode.nim", "import \"./traceplan.nim\"\n").len == 1
    doAssert problems("decode.nim", "import \"./toseg.nim\"\n").len == 1
    # statements cut at `;` or after a `:`, `as` renames, climbing paths
    for planted in [
      "import std/math; import parseSEG", "when true: import parseSEG",
      "when defined(x): when true: import parseSEG", "if true: import parseSEG",
      "import ./../../deps/parseSEG/src/parseSEG",
      "import parseSSVIB/../../deps/parseSEG/src/parseSEG", "import ./toseg as t",
      "import ./[types, toseg as ts]", "import std/math, ./toseg as t",
      "import std/[math as m], parseSEG as p",
    ]:
      doAssert problems("decode.nim", planted & "\n").len >= 1, planted
    doAssert problems("decode.nim", "import std/math as m; import ./types as t\n").len ==
      0
    doAssert problems(
      "toseg.nim",
      "when defined(windows): import std/winlean\n" &
        "else: import std/posix\nimport parseSEG as seg\n",
    ).len == 0
    doAssert moduleNames("import std/[a, b], ./c\nfrom d/e import f\n") ==
      @["std/a", "std/b", "./c", "d/e"]

  block decoderStandalone:
    ## The decoder modules compile with only `src` on the path: no parseSEG, no
    ## dependency, whatever the configuration files add.
    for m in ["types", "sweep", "decode", "units"]:
      let cmd =
        quoteShell(getCurrentCompilerExe()) & " check --hints:off --warnings:off " &
        "--skipCfg --skipUserCfg --skipParentCfg --skipProjCfg --path:" &
        quoteShell(srcDir) & " " & quoteShell(srcDir / "parseSSVIB" / (m & ".nim"))
      let (output, code) = execCmdEx(cmd)
      doAssert code == 0, m & " does not compile with only src on the path:\n" & output

when isMainModule:
  main()
