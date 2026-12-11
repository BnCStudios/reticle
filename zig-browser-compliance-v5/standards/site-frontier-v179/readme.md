# Checkpoint 179: shape single-line headings inside ordered Grid tiles

The fixed, noninteractive route now preserves a nested heading's real
line strut, measured text contribution and source order. It admits a
zero-alpha underline and empty inert overlay only when neither can
paint or supply an action under the current profile. Changes in
visibility, wrapping, links or overlay ownership still refuse.

Four authored comparisons matched pinned Chromium in heading position,
size and the following boxes, with no overlay paint or actions. The
glyph raster was not pixel-exact. Nine unsupported combinations emitted
zero bytes. Source order, title typography and captured font provenance
remain checked. In the supplemental replay of unchanged homepage
HTML/CSS, the original heading passes admission and the genuine nested
picture now refuses. This is not a whole-page paint claim; the original
headline's precise shaping is not reached through that picture path.

The frozen ten unchanged originals remain **1/10** complete at 1280×800,
scripts off; both Bootstrap PNGs are unchanged. All **2,067** retained
outputs are byte-identical. 338 cascade, 354 intake, 120 layout passed.
Pinned counts are unchanged: CSS **2,930/40,514 (7.23%)**, JS
**9,250/53,832 (17.18%)**, HTML tree **1,956/1,973 (99.14%)**.
The quick retained-fixture smoke check supplements, not replaces, the
full regression gate. It inherits the existing launcher stack limits.
