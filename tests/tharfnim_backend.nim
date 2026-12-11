when defined(feature.harfbuzzy.harfnim) or defined(feature.figdraw.textBackendHarfnim):
  import std/[os, sequtils, unittest]
  import harfbuzzy/harfnim_backend

  const fixtures = currentSourcePath().parentDir / "fixtures" / "outlines"

  suite "Harfnim backend":
    test "maps ASCII and mixed-direction fallback glyphs to source bytes":
      let primary = typefaceFromFile(fixtures / "quadratic.ttf")
      let fallback = typefaceFromFile(fixtures / "layout.ttf")
      let context = initShapeContext(primary, [fallback])

      let ascii = context.shapeParagraph("A A")
      require ascii.logicalRuns.len == 1
      check ascii.logicalRuns[0].typefaceIndex == 0
      check ascii.logicalRuns[0].glyphRangeForCodepoint("A A", 2) ==
        GlyphRange(glyphStart: 2, glyphEnd: 3)

      let text = "A \u0628 A"
      let mixed = context.shapeParagraph(text)
      require mixed.logicalRuns.len == 3
      check mixed.logicalRuns.mapIt(it.typefaceIndex) == @[0, 1, 0]
      let rtl = mixed.logicalRuns[1]
      check rtl.textRun.direction == Direction.rtl
      check (rtl.textRun.byteStart, rtl.textRun.byteEnd) == (2, 4)
      check not rtl.hasMissingGlyphs
      check rtl.glyphRangeForCodepoint(text, 2) == GlyphRange(
        glyphStart: 0, glyphEnd: 1
      )
      require mixed.logicalRuns[2].glyphRun.len > 0
      check mixed.logicalRuns[2].glyphRun.glyphs[^1].cluster == 5

    test "draws cubic and quadratic glyph outlines":
      for (name, curve) in [
        ("quadratic.ttf", OutlineCommandKind.quadraticTo),
        ("cubic.otf", OutlineCommandKind.cubicTo),
      ]:
        let face = typefaceFromFile(fixtures / name)
        let glyph = face.font.nominalGlyph(uint32('A'))
        require glyph != 0
        let commands = face.font.glyphOutline(glyph)
        check commands.anyIt(it.kind == curve)
        check commands[^1].kind == OutlineCommandKind.closePath
        check face.font.glyphOutline(face.font.nominalGlyph(uint32(' '))).len == 0

    test "draws hinted outlines in device pixels":
      for name in ["quadratic.ttf", "cubic.otf"]:
        let face = typefaceFromFile(fixtures / name)
        let glyph = face.font.nominalGlyph(uint32('A'))
        require glyph != 0
        let ppem = 13'f32
        let scale = ppem / face.face.upem.float32
        let raw = face.font.glyphOutline(glyph)
        var outcome: HintOutcome
        let plain =
          face.font.hintedGlyphOutline(glyph, ppem, outcome, GlyphHinting.none)
        check outcome == HintOutcome.hoUnhinted
        check face.font.hintedGlyphOutline(glyph, ppem, GlyphHinting.none) == plain
        require plain.len == raw.len
        for i, command in plain:
          check command.kind == raw[i].kind
          if command.kind != OutlineCommandKind.closePath:
            check abs(command.to.x - raw[i].to.x * scale) <= 1 / 64
            check abs(command.to.y - raw[i].to.y * scale) <= 1 / 64

        let hinted = face.font.hintedGlyphOutline(glyph, ppem, outcome)
        check outcome == HintOutcome.hoAutohint
        check face.font.hintedGlyphOutline(glyph, ppem) == hinted
        require hinted.len > 0
        check hinted[^1].kind == OutlineCommandKind.closePath
        var xMin, hintedXMin = Inf.float32
        for command in plain:
          if command.kind != OutlineCommandKind.closePath:
            xMin = min(xMin, command.to.x)
        for command in hinted:
          if command.kind != OutlineCommandKind.closePath:
            hintedXMin = min(hintedXMin, command.to.x)
        # Light hinting leaves the horizontal axis alone.
        check abs(hintedXMin - xMin) <= 1 / 64

        check face.font.hintedGlyphOutline(face.font.nominalGlyph(uint32(' ')), ppem).len ==
          0
        check face.font.hintedGlyphOutline(glyph, 0).len == 0
        check face.font.hintedGlyphOutline(glyph, 4096).len == 0
        check face.font.hintedGlyphOutline(uint32.high, ppem, outcome).len == 0
        check outcome == HintOutcome.hoMissing

    test "full hinting fits the horizontal outline without changing advances":
      for name in ["quadratic.ttf", "cubic.otf"]:
        let face = typefaceFromFile(fixtures / name)
        let glyph = face.font.nominalGlyph(uint32('A'))
        require glyph != 0
        let advance = face.font.horizontalAdvance(glyph)
        let light = face.font.hintedGlyphOutline(glyph, 13)
        var outcome: HintOutcome
        let full = face.font.hintedGlyphOutline(glyph, 13, outcome, GlyphHinting.full)
        require outcome == HintOutcome.hoAutohint
        require light.len > 0 and full.len > 0
        check full[0].to.x != light[0].to.x
        check face.font.hintedGlyphOutline(glyph, 13, GlyphHinting.full) == full
        check face.font.horizontalAdvance(glyph) == advance

    test "changes advance-independent outline bounds at a variable location":
      var face = typefaceFromFile(fixtures / "variable.ttf")
      let glyph = face.font.nominalGlyph(uint32('A'))
      let width = face.font.glyphExtents(glyph).width
      let advance = face.font.horizontalAdvance(glyph)
      face.font.setVariations([initVariation(toTag("wght"), 900)])
      check face.font.glyphExtents(glyph).width == width + 100
      check face.font.horizontalAdvance(glyph) == advance
      face.font.setVariations([])
      check face.font.glyphExtents(glyph).width == width
