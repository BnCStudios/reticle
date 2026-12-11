# v231: CSSOM flow percentage sides
A verified ordinary direct block can resolve percentage margins and padding
from the actual winning definite content width on its parent, not the width
of the target, viewport, or previously measured reference. Existing positioned
containing-block logic remains separate. Unknown or non-block parents,
irreducible parent widths, and automatic margin distribution stay held.

The unchanged margin-computed WPT matches all eight actual assertions and
round-trips, including the separate normalized inline sides and 200px parent.
Sixteen authored reference values match with varying parent and child widths;
six explicit scope refusals and 103 CSSOM units pass. This is scoped computed
value support, not general CSS auto margin or flex layout.

Pinned CSS 2,977/40,514 (7.35%), JavaScript unchanged 9,503/53,832 (17.65%),
HTML tree unchanged 1,956/1,973 (99.14%). All 2,067 retained renderer results
unchanged, with 1/10 original scripts-off first frames and the same Bootstrap pair.
