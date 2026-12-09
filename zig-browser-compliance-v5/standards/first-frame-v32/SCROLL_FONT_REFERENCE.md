# Frozen Bootstrap first-frame scroll and typography reference

Reference only. No Zig pass, stylesheet change, or runtime behavior change is claimed.

The exact captured HTML and both stylesheet responses are SHA-256 checked. In two fresh,
offline, scripts-disabled Chromium 158.0.8127.107 contexts per viewport, the harness leaves
the root smooth-scroll declaration alone or sets only that CSSOM declaration to auto after
SRI has validated the original stylesheet, before sampling the first stable frame. No
fragment, history restoration, scripted scroll, interactions, or root/body snap are present.
At 767, 768, and 1280 by 800 CSS pixels the observed scroll offsets stayed zero; rendered RGB,
visible button/link/input geometry (7, 19, 19 controls respectively), and all measured text
rectangles matched exactly within each pair. This is not an assertion about captures
following scrolling, restoration, snapping, or only partially observed animation.

The separately owned, tall document gets a same-document fragment navigation from a link.
With smooth on the root, Chromium exhibited intermediate viewport positions on the way
to 2418 CSS px. With auto on the root, including with smooth on the body, it showed no
intermediate positions and reached the same terminal offset. Sample timing is not a golden.
[CSS Overflow §3.4](https://www.w3.org/TR/css-overflow-3/#smooth-scrolling) describes the
root-to-viewport propagation rule. The pinned JS-driven WPT case has not been executed in
this pass; do not add these results to the static reftest total.

In the recorded Linux environment, CDP reported NotoSans-Regular for brand text,
Share, Week, sidebar label, ordinary table cells and both headings; and NotoSans-Bold
for the table header. The family stack and selected face are separate fields.
The heading computes to 28.103, 28.112, and 32 CSS px across the three widths, with
fractional line height. These are observed reference values, not fixed constants for
the Zig implementation. Their text ranges supplement, not replace, the control rectangles.
[CDP CSS platform-font method](https://chromedevtools.github.io/devtools-protocol/tot/CSS/#method-getPlatformFontsForNode).

Engineering implication: an explicit, freshly fixed viewport capture with no scroll trigger can
treat scroll behavior as immaterial to current pixels, but refuse it on any unverified dynamic
path. Keep the exact archived inputs, enforce the fixed-frame preconditions in the Zig entry
point, and test fragment/restoration separately instead of changing the reduced-motion preference.
Resolve real line height and fonts before certifying the Bootstrap frame. Do not change Burin
revisions in the same differential.

Candidate installed files for a future controlled-font comparison (Fontconfig lookup, not a CDP file path):
```
89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d  /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf
e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5  /usr/share/fonts/truetype/noto/NotoSans-Bold.ttf
```
