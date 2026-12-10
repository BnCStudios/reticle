# Native absolute positioning through static blocks

The certified ordinary block path separates two things:

1. The actual absolute containing block is the nearest supported positioned
   ancestor's padding box. Intervening static normal-flow block wrappers
   do not capture it. If no qualifying ancestor exists, explicit offsets
   use the initial containing block.
2. An auto inset can have a hypothetical static position. The certified
   first-child lane computes it from the immediate settled parent's
   content origin, then expresses that coordinate relative to the actual
   containing block. It does not use the distant ancestor's padding as a
   substitute. An unproved earlier flow sibling is still a refusal.

A resolved non-stacking, absolutely positioned block can provide a
containing block for another absolute box; both are laid out and painted
at their actual used coordinates. Unmodeled stacking contexts, transformed
wrappers, formatted/floating/fragmented intermediates, and unsupported
inline/subtree cases remain fail-closed. This does not implement general
static positioning or CSS anchor positioning.

An empty standards-mode root can now place its own authored absolute or
fixed border box while its background continues to paint the canvas.
The root profile does not pretend to support positioning a nonempty
document root, fixed descendants, or viewport animation/scroll changes.

The replay checks Git blob and SHA-256 identity of each untouched test
and reference, the pinned Chromium binary and trusted font assets.
Closed test receipts and authored full-frame RGB controls are separate;
only genuine exact original pairs count toward 40,514 pinned CSS IDs.
