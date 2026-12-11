# Grid declaration ordering and non-grid computed-shorthand cascade

Track genuine Grid longhand order in declaration fallback, where
grid-auto-flow precedes the implicit axis tracks. This corrects two
baseline-disagreeing cssText controls with CSS-wide/important mixtures.
All five normal-sandbox Chromium declaration-state controls now match.
The three newly measured original style-state files passed both the
old and new binaries: 141+11+6 assertions. They are coverage confirmation,
not a claim of 158 new behaviors. The v247 grid/grid-template original
setter pair retains all 91 assertions. Declaration units 364/364.

A bounded author-layer API now computes the Grid shorthands on a real
non-grid witness. Expand before per-component importance and specificity,
resolve CSS length units from the applicable font, and reconstruct
Chromium's computed style output independently of the specified getter.
One original unmodified WPT is newly implemented (important grid-template),
five distinct computed authored controls match and active Grid is safely
refused instead of returning a specified value. Computed units 112/112.

This is independent of live DOM wiring, active Grid shorthand layout, and
all paint. The candidate has two production leaves and three optional
standalone proof programs/scripts; no renderer modifications.
