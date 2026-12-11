## Harfnim shaping and glyph outlines with Harfbuzzy paragraph layout.

import std/options
import pkg/harfnim
import pkg/harfnim/script as scriptTags
import pkg/harfnim/shape as shaping

export harfnim.HintOutcome

type
  Blob* = string
  Face* = harfnim.SfntFont
  Font* = harfnim.ShaperFont
  Codepoint* = uint32
  Position* = int32
  EmbeddingLevel = uint8
  Tag* = harfnim.Tag
  Script* = distinct uint32
  Language* = harfnim.Language

  BidiMode* {.pure.} = enum
    unicode ## Resolve mixed-direction text using Harfnim.
    singleDirection ## Assume the entire paragraph has the specified direction.

const defaultBidiMode = BidiMode.unicode

include private/paragraph_types, private/harfnim_bidi

const
  featureGlobalStart* = 0'u32
  featureGlobalEnd* = uint32.high
  scriptInvalid* = Script(0)
  scriptCommon* = Script(0x5A797979) # Zyyy
  scriptInherited* = Script(0x5A696E68) # Zinh
  scriptUnknown* = Script(0x5A7A7A7A) # Zzzz
  scriptArabic* = Script(0x41726162) # Arab
  scriptDevanagari* = Script(0x44657661) # Deva
  scriptEmoji* = Script(0x5A737965) # Zsye
  scriptHebrew* = Script(0x48656272) # Hebr
  scriptLatin* = Script(0x4C61746E) # Latn
  languageInvalid* = Language()

proc toTag*(value: string): Tag =
  if value.len == 0:
    raise newException(ValueError, "tag string is empty")
  harfnim.tagFromStr(value)

proc `$`*(script: Script): string =
  harfnim.toStr(Tag(uint32(script)))

proc toLanguage*(value: string): Language =
  harfnim.parseLanguage(value)

proc hasLanguage(language: Language): bool =
  language.tag.len > 0

proc defaultLanguage*(): Language =
  languageInvalid

proc scriptFor*(codepoint: Codepoint): Script =
  if isEmojiCodepoint(codepoint):
    return scriptEmoji
  Script(uint32(scriptTags.tag(harfnim.scriptFor(codepoint))))

proc resolveBidiLevels(
    codepoints: openArray[Codepoint], direction: ParagraphDirection, mode: BidiMode
): tuple[baseDirection: Direction, levels: seq[EmbeddingLevel]] =
  harfnimLevels(codepoints, direction)

proc initFeature*(
    tag: Tag, value = 1'u32, start = featureGlobalStart, ending = featureGlobalEnd
): Feature =
  Feature(tag: tag, value: value, start: start, ending: ending)

proc initVariation*(tag: Tag, value: float32): Variation =
  Variation(tag: tag, value: value)

proc initBlob*(data: string): Blob =
  data

proc initFace*(blob: Blob, index: Natural = 0): Face =
  harfnim.parseFontString(blob, index)

proc initTypeface*(face: Face): Typeface =
  Typeface(face: face, font: harfnim.newShaperFont(face))

proc typefaceFromFile*(path: string, index: Natural = 0): Typeface =
  initTypeface(initFace(readFile(path), index))

proc upem*(face: Face): int =
  int(face.unitsPerEm)

proc setVariations*(font: var Font, variations: openArray[Variation]) =
  var coords = newSeqOfCap[tuple[tag: uint32, value: float32]](variations.len)
  for variation in variations:
    coords.add (uint32(variation.tag), variation.value)
  harfnim.setVariations(font, coords)

proc nominalGlyph*(font: Font, codepoint: Codepoint): Codepoint =
  uint32(harfnim.nominalGlyph(font, codepoint).get(harfnim.GlyphId(0)))

proc hasGlyph*(font: Font, codepoint: Codepoint): bool =
  nominalGlyph(font, codepoint) != 0

proc horizontalAdvance*(font: Font, glyph: Codepoint): Position =
  harfnim.hAdvance(font, harfnim.GlyphId(glyph))

proc glyphExtents*(font: Font, glyph: Codepoint): GlyphExtents =
  let extents = harfnim.glyphExtents(font, harfnim.GlyphId(glyph))
  if extents.isNone:
    raise newException(ValueError, "glyph has no extents")
  let e = extents.get
  GlyphExtents(
    xBearing: e.xBearing, yBearing: e.yBearing, width: e.width, height: e.height
  )

func outlineCommand(op: harfnim.DrawOp, scale: float32): OutlineCommand =
  template point(p: harfnim.DrawPoint): OutlinePoint =
    OutlinePoint(x: float32(p.x) * scale, y: float32(p.y) * scale)

  case op.kind
  of harfnim.DrawOpKind.moveTo:
    OutlineCommand(kind: OutlineCommandKind.moveTo, to: point(op.to))
  of harfnim.DrawOpKind.lineTo:
    OutlineCommand(kind: OutlineCommandKind.lineTo, to: point(op.to))
  of harfnim.DrawOpKind.quadraticTo:
    OutlineCommand(
      kind: OutlineCommandKind.quadraticTo, to: point(op.qTo), control1: point(op.qCtrl)
    )
  of harfnim.DrawOpKind.cubicTo:
    OutlineCommand(
      kind: OutlineCommandKind.cubicTo,
      to: point(op.cTo),
      control1: point(op.c1),
      control2: point(op.c2),
    )
  of harfnim.DrawOpKind.closePath:
    OutlineCommand(kind: OutlineCommandKind.closePath)

proc glyphOutline*(font: Font, glyph: Codepoint): seq[OutlineCommand] =
  var commands: seq[OutlineCommand]
  proc collect(op: harfnim.DrawOp) =
    commands.add outlineCommand(op, 1.0'f32)

  discard harfnim.drawGlyph(font, harfnim.GlyphId(glyph), collect)
  result = move(commands)

type GlyphHinting* {.pure.} = enum
  ## Grid fitting applied by `hintedGlyphOutline`.
  none ## Scale the outline to the pixel size without fitting it.
  light
    ## Fit the vertical axis only, with the font's TrueType bytecode when
    ## it has some and HarfNim's automatic hinter otherwise. Advances and
    ## horizontal positions stay unhinted.
  full
    ## Fit both axes with the font's TrueType bytecode or HarfNim's
    ## automatic hinter. Shaping advances stay unhinted.

proc hintedGlyphOutline*(
    font: Font,
    glyph: Codepoint,
    ppem: float32,
    outcome: var HintOutcome,
    hinting = GlyphHinting.light,
): seq[OutlineCommand] =
  ## Returns the glyph's device-pixel outline and reports whether it was
  ## grid-fitted, scaled without fitting, or missing in `outcome`.
  let (engine, mode) =
    case hinting
    of GlyphHinting.none:
      (harfnim.heNone, harfnim.smLight)
    of GlyphHinting.light:
      (harfnim.heAuto, harfnim.smLight)
    of GlyphHinting.full:
      (harfnim.heAuto, harfnim.smFull)
  var commands: seq[OutlineCommand]
  proc collect(op: harfnim.DrawOp) =
    commands.add outlineCommand(op, 1.0'f32 / 64.0'f32)

  outcome = harfnim.drawHintedGlyph(
    font,
    harfnim.GlyphId(glyph),
    float64(ppem),
    collect,
    harfnim.smoothTarget(mode),
    engine,
  )
  result = move(commands)

proc hintedGlyphOutline*(
    font: Font, glyph: Codepoint, ppem: float32, hinting = GlyphHinting.light
): seq[OutlineCommand] =
  ## Returns a glyph's contours in device pixels, with Y upwards and the
  ## glyph origin at (0, 0). Sizes or glyphs the font does not hint come
  ## back unhinted at the same scale. The sequence is empty for a glyph
  ## without a usable outline or a `ppem` outside (0, 2048].
  var outcome: HintOutcome
  hintedGlyphOutline(font, glyph, ppem, outcome, hinting)

proc shapeRun*(
    font: Font, text: string, run: TextRun, options = ShapeOptions()
): ShapedRun =
  if run.byteStart < 0 or run.byteEnd < run.byteStart or run.byteEnd > text.len:
    raise newException(ValueError, "text run byte range is outside the input text")
  if uint64(run.byteEnd) > uint64(uint32.high):
    raise newException(ValueError, "text run byte range does not fit glyph clusters")
  if options.shapers.len > 0 and "ot" notin options.shapers:
    raise newException(ValueError, "Harfnim supports the OpenType shaper")

  var buffer = harfnim.newBuffer()
  buffer.pushStr(text[run.byteStart ..< run.byteEnd])
  buffer.direction =
    case run.direction
    of Direction.ltr: harfnim.dirLeftToRight
    of Direction.rtl: harfnim.dirRightToLeft
    of Direction.ttb: harfnim.dirTopToBottom
    of Direction.btt: harfnim.dirBottomToTop
    of Direction.invalid: harfnim.dirInvalid
  if uint32(run.script) notin [uint32(scriptInvalid), uint32(scriptUnknown)]:
    buffer.script = some(harfnim.Script(uint32(run.script)))
  if run.language.hasLanguage:
    buffer.language = some(run.language)
  for flag in options.flags:
    buffer.flags = harfnim.BufferFlags(uint32(buffer.flags) or (1'u32 shl ord(flag)))
  buffer.clusterLevel = uint32(ord(options.clusterLevel))

  if run.direction == Direction.rtl:
    for i in 0 ..< buffer.len:
      let mirrored = harfnim.mirroringFor(buffer.info[i].glyphId)
      if mirrored.isSome and hasGlyph(font, mirrored.get):
        buffer.info[i].glyphId = mirrored.get

  let features = if run.features.len > 0: run.features else: options.features
  var engineFeatures = newSeqOfCap[harfnim.Feature](features.len)
  for feature in features:
    engineFeatures.add harfnim.newFeature(
      feature.tag, feature.value, feature.start, feature.ending
    )
  shaping.shape(font, buffer, harfnim.withDefaultFeatures(engineFeatures))

  result.textRun = run
  result.glyphRun.glyphs = newSeqOfCap[Glyph](buffer.len)
  for i in 0 ..< buffer.len:
    let
      info = buffer.info[i]
      pos = buffer.pos[i]
    result.glyphRun.glyphs.add Glyph(
      codepoint: info.glyphId,
      cluster: info.cluster + uint32(run.byteStart),
      flags: uint32(harfnim.flagsOf(info)) and harfnim.DefinedGlyphFlagBits,
      xAdvance: pos.xAdvance,
      yAdvance: pos.yAdvance,
      xOffset: pos.xOffset,
      yOffset: pos.yOffset,
    )

include private/paragraph
