import harfbuzzy/private/bidi_config

when useHarfnimBidi:
  import std/[os, sequtils, unittest]
  import harfbuzzy

  static:
    doAssert not paragraphUsesFriBidi
    doAssert not declared(loadFribidi)

  when declared(loadHarfbuzz):
    loadHarfbuzz()

  suite "HarfBuzz shaping with HarfNim bidi":
    test "assigns embedding levels to letters, paired brackets, and digits":
      check ParagraphOptions().bidiMode == BidiMode.harfnim
      check initParagraphOptions().bidiMode == BidiMode.harfnim
      var levels: seq[int]
      for run in bidiRuns("A (\u0628 12) A"):
        for i in run.codepointStart ..< run.codepointEnd:
          check i == levels.len
          levels.add run.level.levelValue
      check levels == @[0, 0, 0, 1, 1, 2, 2, 0, 0, 0]
      expect ValueError:
        discard bidiRuns("A", ParagraphOptions(bidiMode: BidiMode.fribidi))

    test "shapes mixed-direction text with native font fallback":
      const fixtures = currentSourcePath().parentDir / "fixtures" / "outlines"
      let context = initShapeContext(
        typefaceFromFile(fixtures / "quadratic.ttf"),
        [typefaceFromFile(fixtures / "layout.ttf")],
      )
      let paragraph = context.shapeParagraph("A \u0628 A")
      require paragraph.logicalRuns.len == 3
      check paragraph.baseDirection == Direction.ltr
      check paragraph.logicalRuns.mapIt(it.typefaceIndex) == @[0, 1, 0]
      let rtl = paragraph.logicalRuns[1]
      check rtl.textRun.direction == Direction.rtl
      check (rtl.textRun.byteStart, rtl.textRun.byteEnd) == (2, 4)
      check not rtl.hasMissingGlyphs
