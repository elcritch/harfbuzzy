# Included after the paragraph types in each shaping backend.
import pkg/harfnim/bidi as harfnimBidi

proc harfnimLevels(
    codepoints: openArray[Codepoint], direction: ParagraphDirection
): tuple[baseDirection: Direction, levels: seq[uint8]] =
  let base =
    case direction
    of ParagraphDirection.autoDetect: harfnimBidi.bdAuto
    of ParagraphDirection.ltr: harfnimBidi.bdLtr
    of ParagraphDirection.rtl: harfnimBidi.bdRtl
  let resolved = harfnimBidi.bidiLevels(codepoints, base)
  result.baseDirection = if resolved.baseLevel == 1: Direction.rtl else: Direction.ltr
  result.levels = resolved.levels
