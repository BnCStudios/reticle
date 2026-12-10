# CSS color paint v87

Light-dark now reaches the native used-color path. It resolves against the winning color scheme, chooses only the selected color after validating both branches, and uses the real current color. An inherited foreground consumes the parent's computed result rather than selecting a second branch in the child's scheme.

Opaque HSL now supports finite extended saturation up to the bounded numeric cap in modern syntax. Conversion preserves the extended components until SDR output quantization. The pinned Chromium comparator still clamps saturation at 100% in comma syntax, so the native comma lane follows the compatibility behavior. Neither change enables general out-of-gamut color-space mapping, nonopaque HSL painting, or extended HSL lightness.

The scoped four-family replay examines original script-free color, cascade, color-adjustment and custom-property fixtures. It preserves HTML versus XHTML MIME, derives the test/reference relation from the pinned WPT manifest, verifies both exact Git blobs, uses the original fuzzy range only when the manifest provides it, compares the full nonuniform 800×600 rasters, and blocks every browser request except the original pair. The two XYZ additions are already-renderable original fuzzy fixtures newly verified, not new engine behavior. The three HSL/light-dark additions are native behavior changes.

| Newly verified original | Cause |
|---|---|
| /css/css-color/hsl-011.html | Extended modern saturation and legacy compatibility |
| /css/css-color/light-dark-currentcolor.html | Used-scheme currentColor branch |
| /css/css-color/light-dark-inheritance.html | Parent computes its foreground before inheritance |
| /css/css-color/xyz-003.html | Original fuzzy metadata permits 1 channel unit over 18,432 pixels |
| /css/css-color/xyz-d65-003.html | Original fuzzy metadata permits 1 channel unit over 18,432 pixels |

All 44 authored probes and all three whole RGB images matched the pinned Chromium. All 2,067 raw prior native frame/status observations were unchanged. The 27 color CSSOM/module tests and 4 cylindrical/RGB module tests passed; duplicate imported tests are not counted as independent feature coverage.

## Scope boundaries

- No credit for color-computed-hsl.html: the intact pinned original exercised 3,753 stock CSSOM assertions. Native satisfies all 3,753 expected values. Exact Chromium completes the entire roster and passes 3,752, failing the final updated 2cqw case after container resize. No original was edited.
- No credit for the ten display-referred Rec.2020 gamma reftests or the LCH/OKLCH extrema that fail the exact Chromium reference relationship. [CSS Color 4](https://drafts.csswg.org/css-color-4/#valdef-color-rec2020) now specifies display-referred pure 2.4 transfer; neither the pinned renderer nor the pinned Chromium follows that curve in these original witnesses.
- Two currentColor originals still fail native strict equality: the antialiased contour of green text painted on its exact same green backdrop differs by one channel at two pixels in the native SVG rasterizer. Their Chromium pairs compare exactly. The test tolerance was not relaxed.

## Replay

Run frontier.py against the sealed full inventory, the v86 aggregate ledger and an exact rebuilt renderer. Pass the workspace and standards paths with --root and --standards, the ledger with --ledger, the native binaries with --candidate and --baseline, the pinned headless Chromium with --chromium, and a result path with --output. --pick restricts a final independent rebuild to exact verified IDs; --reference-all additionally measures refusals and mismatches in an explicit picked roster. authored.py uses the full snapshot CLI and public raster output. replay-large-hsl.py reruns the exact large assertion suite with bounded table capacity, using the existing testharness adapter. The computed-HSL diagnostic is intentionally not a CSS compliance ID.
