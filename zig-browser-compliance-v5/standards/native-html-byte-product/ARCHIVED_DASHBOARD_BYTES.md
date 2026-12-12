# The exact Dashboard through the normal HTTP byte route

This reproduces the original
[Bootstrap Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/)
with both of its held, unchanged linked stylesheets. The exact global CSS
uses both a zero-offset UTF-8 CSS preamble and a SHA-384 integrity value in
the original HTML. The runner independently recomputes all raw lock values
and that raw SRI digest before replay. It provides the same neutral
`text/html` and `text/css` types as the existing archive replay, not
previously unrecorded origin response headers.

Run the ordinary ReleaseSafe `zig-styled-browser` from the exact checkout,
with the archived body and stylesheet files available separately:

```sh
python3 zig-browser-compliance-v5/standards/native-html-byte-product/archived_dashboard_bytes.py \
  --native "$ZIG_STYLED_BROWSER" --chromium "$CHROME" \
  --font /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf \
  --bold /usr/share/fonts/truetype/noto/NotoSans-Bold.ttf --inkscape /usr/bin/inkscape \
  --html "$ARCHIVED_DASHBOARD" --main-css "$PINNED_BOOTSTRAP_CSS" \
  --dashboard-css "$PINNED_DASHBOARD_CSS" --out dashboard-byte-route.json
```

Each native run fetches exactly the archived document and the two CSS bodies,
in order. The complete native frame, not just the asset or SVG hash, is
equal between the checked legacy and byte-aware entry. The latter explicitly
observes 21,872 raw UTF-8 bytes. The CSS still passes the original unsigned
and SRI-authenticated links without substituting bodies.

The pinned Chromium reference is sandboxed and scripts-off; 85 table cells
are present in the unchanged page. The native frame's PNG is byte-identical
to the previously retained original frame: 45,561/1,024,000 RGB pixels
differ from Chromium. This is a whole-frame stability result, not a new
site or a parity claim. No original HTML/CSS or generated PNG is needed in
the repository.
