# Genuine standalone native SVG mask partial opacity over authored canvas

Actual product path, three source files only. The existing strict neutral
integral SVG mask binder records host/resource/consumer and ordered source
DOM owners. Both commit and actual SVG writer recheck that ordering before
using the effect. Existing userSpaceOnUse, simple same-document topology,
computed style, rectangular clip, integer placement, no other paint/group,
plain opaque white consumer and opaque canvas gates stay in place.
The only added input is source rectangle black/white with alpha byte 128;
other source transparency and nonopaque consumer still fail. The active
mask still composites, not ignored. Neutral source-over accumulates on
transparent resource first, then alpha/luminance selects coverage and the
white consumer uses the unchanged native opaque canvas restore.

Pinned Chromium unchanged ordinary test document has RGB(19,113,236)
opaque authored body and authentic SVG x17/y13 24×24 of overlapping
gray/black/white rectangles with signed logical mask and distinct target.
Half-alpha cases include dark mask paint over white plus half-white crossing
it, both resource modes, and a shifted actual x21 on alpha control.
A 2.6 MiB compact production-kernel test matched all 1,728 crop pixels across
legacy opaque and two new controls; compilation cache reclaimed. Actual
writer fixture is prepared with all three positives and four authored holds
(nonopaque consumer, nonneutral source, nonrectangular viewport admission,
group opacity) passed the actual ReleaseSafe writer path 1/1. Independent rasterization
of its emitted snapshot exactly matches three whole Chromium 96×68
frames, 19,584 RGB pixels, and all four holds emitted zero bytes.
No Vercel archive admission or linked CSS/effect change.
