# Legacy HTML bytes in the styled product

The ordinary `--http-html-bytes --certify-static --fixed-first-frame`
loopback entry receives immutable authored HTML response bytes and the same
linked stylesheet as Chromium. Three text owners contain a charset-looking
string: title, CSS comment in style, and an inert JSON script data block.
The actual declaration remains authoritative. The harness checks native
decoder provenance and the resulting decoded-document digest, exact
linked-CSS identity, the painted box and color, and the rendered glyph IDs
from the pinned font's cmap against Chrome's actual DOM text. The baseline
is a real older styled binary rather than a changed source fixture.

In the 45 complete documents, all 45 native encoding, text, linked style and
box observations agree with pinned Chromium. The old binary refuses 27 of
them after decoding the body under a bogus label; all 27 produce zero output
in that baseline. The other 18 are BOM/HTTP authority controls and retain
the same native frames. Each returned native SVG is also rasterized for the
same 128×64 viewport. There are no pixel-exact matches; the largest measured
pixel difference is 321/8,192, primarily typography. This is not a whole
render-parity or WPT/site credit claim. No alternate render mode or fallback
is used in the native CLI.

From `zig-browser-test-profile-v8`:

```sh
zig build verify-html-byte-product \
  -Dstyled-candidate=/absolute/path/to/zig-styled-browser \
  -Dchromium=/absolute/path/to/pinned/chrome-headless-shell \
  -Dfont-regular=/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf
```

The verification script needs Playwright, Pillow and fontTools (test only).
Its standalone flags are shown with `--help`; `--baseline` takes the exact
older styled binary for the full before/after receipt. The product gate
always exercises the native binary supplied by the caller. Chrome and the
font are pinned by digest; reference scripting is disabled and both
engines get only the declared localhost document and stylesheet.
