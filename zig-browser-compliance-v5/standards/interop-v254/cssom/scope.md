# Box Alignment and intrinsic fallback computed axis cascade

Computed Box Alignment uses the existing exact syntax grammar, projects
flow-relative aliases after the declaration is parsed, and derives bare
justify-items legacy from the actual parent. Physical intrinsic-fallback
longhands and shorthand now share parsed axes, matched cascade priority,
and ancestor/font/viewport inputs. A scoped floating-point stabilization
removes up to four ULPs of roundoff near a short decimal; it does not round
general intrinsic dimensions or alter unrelated size serialization.

All 57 assertions across 3 untouched WPTs pass. The new intrinsic fallback
original moves from 0/21 to 21/21 compared with the prior computed probe.
The already-implemented justify-content computed and specified originals
pass 36/36, unchanged and already in the verified ledger. 23 varied
original CSS Alignment/Size files are explicitly held because pinned
Chromium does not pass the whole original. Authored controls independently
verify 11 exact outcomes and four fail-closed boundaries. One fine nonzero
length remains numerically equivalent but uses decimal text instead of
Chromium exponent text; that exact-string mismatch is held, not credited.

Retained: 239 exact Grid assertions across ten originals and all 112
computed CSSOM Zig units. No live DOM, layout, paint, or full CSS parity
claim. Shared declarations and lengths are consumed as authored input,
not browser used values.
