# Field Notes: paint and flow

The PNG compares an actual pinned Chromium screenshot with an Inkscape rasterization of the Zig runtime’s original SVG. Both receive the same authored HTML and separately register the same pinned local Noto Sans Regular/Bold files. Chromium is sandboxed and offline. This does not bundle font binaries or capture a live website.

The JSON receipt checks a standalone horizontal rule, a horizontal rule between siblings, collapsed positive margins, independent solid side thicknesses/colors, and a translucent group containing background, border, and actual trusted outline glyphs. The white text distinguishes one isolated group from opacity applied to each draw separately. Border-corner pixel agreement is observed, not a gate. No whole-frame equality claim.

```sh
python3 -B paint_geometry_diff.py \
  --native /path/to/v36/zig-styled-browser \
  --chromium /path/to/chrome-headless-shell \
  --rasterizer /usr/bin/inkscape \
  --font-regular /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf \
  --font-bold /usr/share/fonts/truetype/noto/NotoSans-Bold.ttf \
  --output-directory .
```

Add `--prior-native /path/to/v35/zig-styled-browser` to record a same-input atomic-refusal comparison.
