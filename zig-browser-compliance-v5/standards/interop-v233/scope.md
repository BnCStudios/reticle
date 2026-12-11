# v233: native default Array species and computed text decoration

Array.slice, map, filter, splice, flat and flatMap use bounded native
default species resolution at their own call stages. Live constructor
and Symbol.species accessors preserve receiver and abrupt completion.
Plain nonarrays ignore the constructor. Splice rechecks mutability and
prototype constraints after the live species getter and before copying
or modifying the array. toSpliced stays separate. Exotic, custom
constructors, cross-realm and capacity-limited cases remain held.

Twenty-two new whole pinned Test262 originals pass in both modes.
All previous raw outcomes and the 70 authored concat behavior controls
remained identical. CLI 16/16, diagnostic VM 239/239.

Native CSSOM computes the text-decoration shorthand with real line, width,
style and color components. The currentcolor reference for inherited
text-decoration-color resolves against the target element rather than
freezing the ancestor's color. Both full untouched WPT files (17 assertions)
match pinned Chromium, and 15 authored controls and 104 CSSOM units pass.
Computed value coverage only; no layout or paint claim for decorations.

CSS 2,979/40,514 (7.35%), JS 9,549/53,832 (17.74%), HTML tree
1,956/1,973 (99.14%). All 2,067 retained renderer outputs unchanged,
one of ten exact original scripts-off first frames and unchanged Bootstrap pair.
