# Responsive heading proof

This is an owned page using Bootstrap's exact h1 size and minimum-width declarations, not the downloaded Bootstrap Dashboard. All source bytes remain identical across both engines. The typography profile mounts only two checksum-pinned local Noto Sans faces; Chromium CDP and native SVG identify which outlines were actually used. Regular 400 is the reference face for requested weight 500, and bold 700 for requested weight 501. Chromium is pinned and routed entirely offline. The responsive-size control keeps the same size declarations but uses a 52px line box; the exact heading uses the Bootstrap 500 / 1.2 pair. Eight widths cover adjacent fractional layout and the breakpoint. Contact sheets show four widths; raw files and JSON contain all eight.

Run from the workspace root:

```sh
X=$(find chromium-reference-local -name chrome-headless-shell -type f | head -1)
python zig-browser-compliance-v5/standards/responsive-v37/visual/responsive_diff.py --chromium "$X" \
  --native wide-conformance-v37/final/bin/zig-styled-browser \
  --output wide-conformance-v37/visual/release
```

No whole-frame matching is implied. The JSON records typed checks, selected pixels, ink boxes, admissions, and exact failure diagnostics. Native failure means zero bytes emitted, not a synthetic native screenshot.

The audited final executable produced 24/24 paired frames. All recorded headline sizes and selected font outlines match, as do the four selected RGB samples per frame. The downstream notice geometry differs by at most 0.000005 CSS px (SVG decimal output roundoff), but the right edge of the rasterized headline ink differs by as much as 5px; other ink bounds differ by at most 1px. The previous final v36 executable refused the same 24 inputs with exit 1 and zero stdout.

The separate exact Dashboard replay uses the three checksum-frozen responses from the earlier Bootstrap capture, served on loopback. To compare, run the existing `wide-conformance-v35/dashboard_cutoff.py` on the target executable as in the v36 gate, then pass its new report and the v36 report to `dashboard_progress.py`. Six of seven modes admit 11 additional CSS rules before all seven refuse without a frame. This is measured admission progress, not a Bootstrap Dashboard screenshot.
