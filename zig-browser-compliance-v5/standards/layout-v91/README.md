# Scoped flex geometry and site replay

- Sticky rows and the supported nested rows draw through the native engine; the integrated engine matched 48 sticky and 12 nested authored outputs pixel-for-pixel.
- Main-axis auto margins in the supported textless horizontal flex scope matched 16 integrated paints. A direct test of the layout kernel additionally matched 120 authored main-axis comparisons. Copy `auto/chromium-auto-test.zig`, `auto/chromium-auto-expected.zig`, and `auto/dashboard-metrics.zig` next to the Zig layout module to run those independent geometry tests. No new WPT credit is claimed for layout.
- The 13 responsive Dashboard viewport observations come from pinned Chromium on the exact held HTML and both linked stylesheets. The separate direct flex geometry test checks widths and main offsets from those observations, not a complete native Dashboard frame.
- The integrated linked Dashboard still produces no native frame: the live offcanvas subtree needs block and inline layout inside a flex item. The exact ten top-level desktop replays also produced zero native frames.
