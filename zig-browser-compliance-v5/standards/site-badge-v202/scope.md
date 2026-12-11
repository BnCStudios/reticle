# Measure the original offscreen positioned badge

The badge uses its real tile owner, actual shrink-to-fit native font
advance, authored insets and padded border box. Committed frame geometry
must prove the entire positioned badge is below the fixed viewport. No
fake visible paint, guessed remainder or lost semantic action. The one
visible row variant explicitly refuses.

Three native authored positives match pinned Chromium under the bounded
scope and twelve negative cases return zero output. The original homepage
now gets through its Product badge to the fourth image asset guard, with
no complete frame. All 2,067 retained outputs and the original paired
Dashboard frames stayed identical; frozen complete site count remains 1/10.
