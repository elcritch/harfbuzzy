const
  useHarfnimBidi* =
    defined(feature.harfbuzzy.harfnimBidi) or defined(features.harfbuzzy.harfnimBidi)
  bundleFriBidi* = not (defined(harfbuzzyNoFribidi) or useHarfnimBidi)
