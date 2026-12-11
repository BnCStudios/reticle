# Resolve bounded font-relative outline calculations

Resolve valid `outline-width` and `outline-offset` linear calc against the
existing font basis before painting. Width clamps at zero; offset keeps
its sign. Invalid percentages cannot override an earlier winner, while
unrepresented viewport/trim/nonlinear/shorthand cases remain held.
No changes to layout edges or the painter's storage.

Four unchanged pinned WPT expressions match Chromium and the native SVG
output of their canonical 30px/0px and 30px/-10px equivalents. Eight invalid
operations do not replace a valid outline. These are operation-level checks,
not full-WPT-file credit. All 2,067 retention outcomes and both original
Dashboard images match; canonical sites remain 1/10.
