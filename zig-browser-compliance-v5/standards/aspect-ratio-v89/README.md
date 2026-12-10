# v89 CSS sizing: Preferred aspect ratio in Flexbox

The native pipeline preserves the authored ratio as a preferred-ratio value.
For certified non-replaced empty single-line row/column flex items, it resolves
a definite preferred or stretched cross-axis contribution on the right
box-sizing basis before resolving flexible lengths. It includes applicable
transferred size in the automatic minimum and resolves ratio-dependent cross
size using the actual final flex slot, rather than the provisional width. A
resolved percentage cross length uses the real flex container block size.
Explicit inline and block lengths are not replaced by a ratio.

Bounded forward main-axis visible overflow preserves the authored parent size
and does not borrow the trailing negative free space from another axis. Cases
requiring reverse overflow, column overflow across later flow siblings,
interactive or text geometry, nested ratio-item contributions, cross-bound
cases not yet proved, wrapping, or fractional ratio transfer are not newly
certified. Unmodified native and Chromium viewport captures were compared
separately; native equality plus pinned Chromium equality is credited, rather
than treating Chromium pixels from one source as native output.

References: CSS Flexbox §4.5 Automatic Minimum Size, §9.2 Main Size
Determination, §9.4 Cross Size Determination, §9.8 Definite and Indefinite Sizes;
CSS Sizing Level 4 §4 Aspect Ratios.

* Eight exact new originals on pinned WPT revision
  87fa1c988337be8a0629c8f78d7a89c8d29d8c32. Prior v88 refused all 12 primary
  candidate pairs. Full scoped residual run selected 1,004 originals: 995
  refused, nine native and Chromium relationships matched, one of those nine
  not credited because its declared Ahem resource did not demand font bytes.
* Eight authored full raster matches with Chromium-measured rectangles; four
  native controls refuse atomically. 212 intake, 70 layout and four Flex tests
  passed with Zig 0.17.1 ReleaseSafe.
* Chromium Headless Shell 158.0.8127.107:
  b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614
* Isolated native candidate SHA:
  f910a0646ab38c7fdd4a2073bd60c08bb16bb6ea5117675021372a947eb9e01c
* General opt-out differential vs exact v88 retained all 2,067 original documents byte-for-byte (1,852 frames, 215 refusals, zero changes).
