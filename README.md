# harfbuzzy

Idiomatic Nim wrappers for HarfBuzz, with the low-level C API supplied by
[`harfbuzz-nim`](https://github.com/nimbase/harfbuzz-nim).

The package has two layers:

- `harfbuzzy/raw`: re-exports the upstream HarfBuzz C API for every build.
- `harfbuzzy`: camelCase, reference-counted Nim wrappers for blobs, faces,
  fonts, buffers, sets, shaping, and subsetting.

## Example

```nim
import harfbuzzy

let typeface = typefaceFromFile("font.ttf")
let run = typeface.shape("hello")

for glyph in run:
  echo glyph.codepoint, " cluster=", glyph.cluster
```

For mixed-direction paragraphs, `harfbuzzy` uses FriBidi for paragraph-level
bidi analysis and HarfBuzz for shaping each directional run:

```nim
let paragraph = typeface.shapeParagraph("abc \u05E9\u05DC\u05D5\u05DD 123")

for run in paragraph.visualRuns:
  for glyph in run:
    echo glyph.codepoint, " cluster=", glyph.cluster
```

Clusters are byte offsets into the original UTF-8 input string. HarfBuzz itself
does not implement the Unicode Bidirectional Algorithm; the paragraph API runs
that step before shaping. Script segmentation uses HarfBuzz's Unicode data for
the full script set, keeps common and inherited characters with adjacent runs,
and separates emoji sequences so a `ShapeContext` can choose an emoji-capable
fallback. `ParagraphOptions.language` supplies the BCP 47 language used for
each detected run.

When the text is known to have a single direction, paragraph shaping can run
without FriBidi. Select the direction explicitly:

```nim
let options = initParagraphOptions(
  baseDirection = ParagraphDirection.ltr,
  bidiMode = BidiMode.singleDirection,
)
let paragraph = typeface.shapeParagraph("hello 世界", options)
```

This mode assumes all text has the specified direction; it does not detect or
resolve mixed-direction text, numbers, punctuation, or bidi controls. Use the
default FriBidi mode for text requiring Unicode bidi analysis. Script
segmentation and `ShapeContext` font fallback remain available. An explicit
`ltr` or `rtl` direction is required, including for empty text.

More shaping controls are available when needed:

```nim
let options = initShapeOptions(
  direction = Direction.ltr,
  script = scriptLatin,
  language = toLanguage("en"),
  features = [toFeature("kern=0")],
  shapers = ["ot"],
  clusterLevel = ClusterLevel.characters,
)

let plan = initShapePlan(typeface, options)
let plannedRun = typeface.shape("hello", plan, options)

echo typeface.face.substitutionFeatureTags()
echo typeface.font.horizontalExtents().lineAdvance
```

For paragraph shaping with font fallback, use a `ShapeContext`:

```nim
let context = initShapeContext(
  typefaceFromFile("latin.ttf"),
  [typefaceFromFile("arabic.ttf")],
  initParagraphOptions(shapers = ["ot"]),
)

let paragraph = context.shapeParagraph("abc \u0633\u0644\u0627\u0645")

for run in paragraph.visualRuns:
  echo run.typefaceIndex, " ", run.textRun.byteStart, "..", run.textRun.byteEnd
```

The primary typeface remains selected wherever it has glyph coverage. Within a
single bidirectional/script run, shaping splits at unsupported codepoints and
uses ordered fallback typefaces for maximal covered segments.

`ShapedParagraph` also exposes logical/visual run index maps and byte/codepoint
to glyph-range helpers for editor and layout integrations.

## Paragraph layout

`harfbuzzy/typesetting` wraps and positions HarfBuzz-shaped text in pixels.
It handles CR, LF and CRLF paragraph boundaries, bidi line ordering, font
fallback, indents, spacing, alignment, and greedy or optimal line breaking.
The result includes positioned glyphs, line ranges, source byte and rune
ranges, and bounds.

```nim
import harfbuzzy
import harfbuzzy/typesetting

let context = initShapeContext(typefaceFromFile("font.ttf"))
let text = context.layoutText("A paragraph to wrap and justify.", 16,
  ParagraphLayoutOptions(width: 240, style: ParagraphStyle(
    align: paJustify, lineBreaking: plbOptimal,
  )),
)
for glyph in text.arrangedGlyphs:
  echo glyph.fontId, " ", glyph.glyphId, " ", glyph.pos
```

Pass a `hyphenation` callback in `ParagraphLayoutOptions` and enable
`style.hyphenate` to use dictionary hyphenation. The optional dictionary data
can be loaded with `harfbuzzy/hyphenation`, which supports Liang patterns in
TeX and LibreOffice formats. Soft hyphens are handled during wrapping.

Set `style.tabStops` to move each tab to the next stop: `tsaLeft` starts the
following text at the stop, `tsaRight` ends it there, `tsaCenter` centers it,
and `tsaDecimal` puts its first `.` on the stop. Stop locations are measured
from the paragraph's leading edge, before indents, and `style.tabInterval`
adds evenly spaced left stops after the last one. Wrapping counts tabs at
their stop widths. Tabs in right-to-left paragraphs keep their shaped width.

```nim
let row = context.layoutText("Item\t$4.50\t12", 16,
  ParagraphLayoutOptions(width: 320, style: ParagraphStyle(tabStops: @[
    TabStop(location: 160, align: tsaDecimal),
    TabStop(location: 280, align: tsaRight),
  ])),
)
```

### Pixie layout

Enable the `pixie` feature with `atlas install --features:pixie` or depend on
`gh:elcritch/harfbuzzy[pixie]`. Import `harfbuzzy/pixie` for the
`layoutText(font, text, options)` and `layoutText(spans, options)` overloads.
They take Pixie fonts or spans and return the same layout representation.
Default styles use Pixie's wrapping. Styled paragraphs use the shared
line breaker. Glyph IDs are Pixie rune values.

### Shared layout storage

`import harfbuzzy/layout` provides `TextLayout[Glyph, Source, Point, Bounds]`
for adapters that place shaped glyphs. It stores glyphs, line ranges, source
and display text, and geometry. Use your own glyph and geometry types. The
storage module can be used without loading HarfBuzz or FriBidi.

## Glyph outlines

HarfBuzzy 0.5.0 adds `font.glyphOutline(glyphId)` for renderers that need vector
contours. It returns owned `OutlineCommand` values for moves, lines, quadratic
and cubic curves, and closed contours. No rendering library is required.

```nim
let glyphId = typeface.font.nominalGlyph(uint32('A'))
for command in typeface.font.glyphOutline(glyphId):
  case command.kind
  of OutlineCommandKind.moveTo, OutlineCommandKind.lineTo:
    echo command.kind, " ", command.to.x, ", ", command.to.y
  of OutlineCommandKind.quadraticTo:
    echo command.control1, " -> ", command.to
  of OutlineCommandKind.cubicTo:
    echo command.control1, " ", command.control2, " -> ", command.to
  of OutlineCommandKind.closePath:
    echo "close contour"
```

Coordinates follow the font's current scale and variations, with Y increasing
upwards. `initTypeface` defaults to units per em. An outline-less glyph such as
a space returns an empty sequence; glyph zero selects `.notdef`. Outlines
require HarfBuzz 7.0 or newer, and remain valid after the font is released.

## Build

The experimental `harfnim` Atlas feature enables
`import harfbuzzy/harfnim_backend` for shaping, paragraph bidi, font fallback,
and glyph outlines with Nim. It shares the paragraph API with `harfbuzzy`.
The standard `harfbuzzy` module remains the entry point for the HarfBuzz
bindings and subsetting.

The HarfNim backend also provides `hintedGlyphOutline(font, glyph, ppem)`,
which returns a glyph grid-fitted for a pixel size, already scaled to device
pixels with Y upwards. The default `GlyphHinting.light` fits only the vertical
axis, and `GlyphHinting.full` fits both axes. Both modes use the font's
TrueType bytecode when available and HarfNim's automatic hinter otherwise.
Shaping advances stay unhinted. `GlyphHinting.none` returns the same scale
without fitting.

Pass a `var HintOutcome` as the fourth argument to read the draw result.
`hoInterpreter` and `hoAutohint` report grid fitting. `hoUnhinted` reports
scaling without fitting, and `hoMissing` reports an empty outline.

Install dependencies with Atlas:

```sh
atlas install
```

Run `atlas install --features:harfnim` to enable the experimental backend.

Run `atlas install --features:harfnimBidi` to keep native HarfBuzz shaping and
use HarfNim for Unicode bidi analysis. Mixed-direction paragraphs default to
`BidiMode.harfnim` in this build. The `paragraphUsesFriBidi` constant lets
consumers conditionally load FriBidi. The `static` feature also omits the
bundled FriBidi build when `harfnimBidi` is enabled.

Run tests:

```sh
nim test
```

`harfbuzzy` requires Nim 2.2.10 or newer and `--mm:arc`, `--mm:orc`, or
`--mm:atomicArc`. Its high-level types own HarfBuzz handles through `=destroy`,
`=copy`, `=dup`, and `=wasMoved` hooks, so callers do not call `hb_*_destroy`
directly. The repository default is `--mm:atomicArc`.

The dependency pins the upstream [`harfbuzz-nim`](https://github.com/nimbase/harfbuzz-nim)
0.3.0 merge commit containing the static C/C++ binding fixes.

Shared builds with Nim's C backend on Linux and macOS discover system HarfBuzz
through `pkg-config`. Windows and C++ builds probe the runtime libraries
at startup. To control loading explicitly on any platform, pass
`-d:harfbuzzRuntime`. FriBidi is dynamically loaded in shared builds.
Atlas consumers can request the `runtime` feature on their Harfbuzzy dependency
to select explicit runtime loading without a compiler switch. The `static`
feature takes precedence when both features are enabled.

In explicit runtime mode, call `loadHarfbuzz` before using the core APIs. A missing
library raises `HarfBuzzLoadError`, so the application can choose a fallback:

```nim
import harfbuzzy

try:
  loadHarfbuzz() # Or loadHarfbuzz(path = "/path/to/libharfbuzz")
  loadFribidi()  # Required for FriBidi paragraph analysis
  echo versionString()
except HarfBuzzLoadError, FriBidiLoadError:
  echo "Use the application's fallback"
```

Set `-d:harfbuzzDynlib=...` and `-d:harfbuzzSubsetDynlib=...` to override
library discovery at build time. Set `-d:harfbuzzyFribidiDynlib=...` for
FriBidi, or pass a filename to `loadFribidi(path = ...)` at runtime.
In explicit runtime mode FriBidi is not loaded until `loadFribidi` is called;
`FriBidiLoadError` is catchable and failed loads can be retried.
Use `-d:harfbuzzyFribidiRuntime` to control FriBidi loading independently of
HarfBuzz. In other shared builds FriBidi is probed automatically at startup.
Call `loadFribidi` before using FriBidi paragraph analysis or raw FriBidi procedures,
and before starting worker threads that use them. Successful loads remain valid
for the process lifetime and cannot be replaced.
Load `HarfBuzzLibrary.Subset` before using subsetting in explicit runtime mode.
HarfBuzzy derives only the procedure pointers it uses from upstream declarations.
Loading resolves them once; calls then go directly to C.
Optional symbols unavailable in the loaded library version remain nil.
Successful HarfBuzz loads remain valid for the process lifetime.
`harfbuzzLibraryStem(library)` is public for custom path discovery; it returns
`harfbuzz`, `harfbuzz-subset`, or `harfbuzz-icu` without platform prefixes or suffixes.
Pass a full filename using `loadHarfbuzz(library, path = ...)` to choose a library
at runtime. Raw C definitions remain in `harfbuzz-nim`.

To download and statically link HarfBuzz 14.2.0 (including its subset library)
and FriBidi 1.0.16, request the `static` Atlas feature in your manifest:

```nim
requires "gh:elcritch/harfbuzzy[static]"
```

Run `atlas install` after changing the requirement. When building this repository
directly, use `atlas install --features:static`. You can also select the same
build path with `-d:harfbuzzyStatic`:

```sh
nim c -r -d:harfbuzzyStatic tests/tharfbuzzy.nim
```

This opt-in build supports Nim's C and C++ backends and requires CMake 3.24 or newer, Meson,
Ninja, and a native C/C++ toolchain. Harfbuzzy enables the upstream
`harfbuzzStatic` mode and supplies the bundled headers and archives, avoiding
system HarfBuzz discovery and linking. Both release archives are pinned by version
and SHA-256 hash. FriBidi
uses its upstream Meson build to generate its Unicode tables and headers.
Build files are cached under the
platform cache directory (for example, `~/.cache/harfbuzzy` on Linux), so later
compiles reuse the same build without downloading the source again. Separate
checkouts, compiler settings, and CMake arguments use separate build directories.
Concurrent builds sharing a directory wait for its native build lock.
The native build uses two jobs by default; set `CMAKE_BUILD_PARALLEL_LEVEL` to
choose another limit.
Override the cache location when needed:

```sh
nim c -d:harfbuzzyStatic \
  -d:harfbuzzyStaticCache=/path/to/cache \
  your_program.nim
```

Pass additional CMake configuration arguments with
`-d:harfbuzzyStaticCmakeArgs="..."`, or select a CMake executable with
`-d:harfbuzzyStaticCmake=/path/to/cmake`. On Windows, the static build requires
MSVC and `--cc:vcc`. Neither HarfBuzz nor FriBidi needs a shared library in this mode.
Run Windows builds from a Visual Studio Developer shell. The native archives
use the static MSVC runtime (`/MT`) by default; if your Nim build uses `/MD`,
pass `-d:harfbuzzyStaticCmakeArgs="-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL"`.
Both native builds use the same compiler and MSVC runtime.

The downloaded source trees retain their upstream `COPYING` files. HarfBuzz uses
its permissive license; FriBidi is LGPL-2.1-or-later. Static linking does not
change either library's license.


For a bundled static HarfBuzz build without building or linking FriBidi, add
`-d:harfbuzzyNoFribidi` alongside `-d:harfbuzzyStatic` (or the Atlas `static`
feature). The default bidi mode can still use an explicitly loaded shared
FriBidi library; otherwise select `BidiMode.singleDirection`.

Windows CI tests dynamic loading with both MSVC and MinGW, using each compiler's
matching vcpkg libraries. Static builds require MSVC on Windows.
The static archives can also be linked into a shared library on Unix.
