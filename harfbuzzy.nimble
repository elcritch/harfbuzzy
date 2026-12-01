version       = "0.8.0"
author        = "elcritch"
description   = "Nim bindings and wrappers for HarfBuzz."
license       = "MIT"
srcDir        = "src"

requires "nim >= 2.2.10"
requires "https://github.com/nimbase/harfbuzz-nim#2781852907457030d71fb700084c1d10770a9593"

feature "static":
  discard
feature "runtime":
  discard

feature "pixie":
  requires "pixie >= 5.0.1"
  requires "vmath"

feature "harfnim":
  requires "https://github.com/nimbase/harfnim#c014b40b23b959602198c4d9fd43ad0b54377120"
