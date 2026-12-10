Apply the frozen two-file diff to exact v91 084ee7104387748e81a7ea0070c3c22072468922.
Run verify.py with --renderer, --chromium, --output, --ahem-css, --ahem-font
using the existing pinned WPT ahem.css/Ahem.ttf resources. All 27 controlled
complete native RGB frames match pinned stock Chromium. Nine unsupported
changes refuse without emitting bytes. Layout unit suite 72/72 and CSS intake
unit suite 217/217 passed, including rollback after sizing changes.

The lane is a bounded explicit-width, inflexible flex-item formatting
context. It measures real used width, isolates and lays out its ordinary
block and inline descendants, supplies proven intrinsic cross-size to
real flex placement, verifies width and paint phase geometry before
publishing, and leaves source DOM order and following row items intact.
Distinct resolution is needed for clipping, scaling, generated content,
nested independent flex/grid, negative margins, overlapping stacking,
or subpixel vertical paint. Representative inline paint uses actual
canonical Ahem and normal inline line fragments, not approximated glyphs.

The paired archived Dashboard run verifies all three exact original bytes
and the pinned Chromium reference PNG. It moves from UnsupportedFlexItem
to UnsupportedFlexOverflow, still 0 native frame bytes. Diagnostic-only
source tracing locates DOM 232 .offcanvas-body, where overflow-y:auto
computes overflow-x:auto too, and where a live nested flex column needs
real scroll/clip containment. The final patch contains no diagnostic code.
Chromium responsive observations cover 375, 767, 768, 991, 992, 1280, 1440.
