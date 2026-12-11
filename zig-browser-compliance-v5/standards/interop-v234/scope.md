# v234: native computed text-emphasis shorthand

The native CSSOM layer computes the emphasis shape and color together. It
preserves the currentcolor reference through inheritance, and resolves it
against the queried element. Explicit author choices, orientation-sensitive
supported defaults, and quoted custom marks are kept distinct. The pinned
Chromium horizontal implicit filled shorthand produces dot, while CSS
Text Decoration 4 specifies circle; this discrepancy remains an explicit
hold, not a forced mapping or silently enrolled result.

All seven assertions and round-trips from the untouched original WPT match
pinned Chromium. Fifteen independent authored controls match, and one
declared interoperability disagreement refuses. CSSOM 105/105. Computed
value support is not shaping or emphasis paint support.

Pinned CSS 2,980/40,514 (7.36%), JS 9,549/53,832 (17.74%), HTML tree
1,956/1,973 (99.14%). All 2,067 retained renderer outcomes unchanged; one
of ten exact original scripts-off first frames, same Bootstrap pair.
