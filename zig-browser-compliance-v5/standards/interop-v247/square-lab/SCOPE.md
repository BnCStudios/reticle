# Detached square opaque background proof

This lab uses separately pinned upstream source PNGs, not archived deployed page
responses. The Chromium reference uses only an authored page and its one image
on an intercepted, offline invented origin. It checks actual CSSOM device
geometry (45×80 at x7 y5, DPR1) and an independent per-channel 2×2 sum / 4
prediction against every pixel of a 64×96 viewport, for both source images.
No Chromium screenshot pixels are fed into native painting.

The candidate consumes a typed, independently proven square tile and equal
opaque clip, exact 2:1 downsample in both axes, at most 128 per axis and 4096
device pixels. It uses the existing native Q4 kernel and PNG encoder. The
test-only comparator verifies RGB against an independently pinned raw browser
witness, then checks the emitted PNG envelope, CRC and inflated row bytes. It
requires negative results for different ratios, partial clip, size cap and
nonopaque pixels. No automatic CSS eligibility, radius/partial coverage,
composition, production integration, site-frame or standards credit.

Run square-oracle.py to build the detached browser reference with the pinned
Chromium and two exact local source PNGs. Run native-replay.py with that result
and the existing Zig source paths. Neither source PNG nor raw witness is
shipped. Use --help for all path parameters, and --verify-only on the native
runner to check all fixture pins without compilation.
