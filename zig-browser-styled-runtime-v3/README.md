# Styled local browser runtime

`zig-styled-browser PORT` makes one real Sluice HTTP request to
`127.0.0.1:PORT/fixture`. The bounded HTML/CSS intake parses the body,
computes its supported styles and produces a single layout. That layout
drives both Burin's SVG instance stream and the agent's actionable rectangles.
The stdout snapshot is serialized only after both outputs succeed.

Build with Zig 0.17.1 and Python 3. Keep the sibling repos from this checkpoint
beside this directory. The dependency pins match the unstyled runtime.

```sh
zig build audit -j2
zig build -j2
./zig-out/bin/zig-styled-browser PORT > snapshot.json
```

The integration tests serve their own local fixtures without external calls.
After a successful run, save `svg` to an SVG file or use `actions` for the
available labels and rectangles. The generation and IDs identify this
one-shot snapshot only. Static mode is inspection-only. The scripted mode below supports bounded named activation.

Support is limited to the CSS intake's bounded fixture subset. Positive
integer px width/height on layout-owning blocks set content-box dimensions;
values that require horizontal or text overflow are explicitly rejected.
CSS color maps to glyph paint, not backgrounds. Disabled
controls remain in paint but never enter the action list. Offscreen and
`display:none` controls do not paint or enter the action list. Rich text shaping, external browsing, persistent session, and physical display are not verified.

Regenerate the saved proof using a real local request:

```sh
python3 -B tests/demo.py zig-out/bin/zig-styled-browser demo
```

## Native scripted fixture and viewport

The same executable can use bounded stdin or real IPv4 loopback Sluice:

```sh
./zig-out/bin/zig-styled-browser snapshot --viewport 300 220 --scroll 24 < fixture.html
./zig-out/bin/zig-styled-browser snapshot --certify-static --fixed-first-frame < fixture.html
./zig-out/bin/zig-styled-browser snapshot --scripted < ../zig-browser-js-dom-v4/fixtures/confirm.html
./zig-out/bin/zig-styled-browser snapshot --activate 1 confirm --activate 2 finish \
  < ../zig-browser-js-dom-v4/fixtures/confirm.html
```

`--fixed-first-frame` starts a new inspection-only capture at the initial
zero offset. It requires `--certify-static` and cannot be combined with
explicit scroll, activation, scripted/stable mode, or fixture block flow.
Only in this scope can an otherwise supported frame disregard literal
`scroll-behavior`: no session history, scripts, fragment, restoration, or
scroll action can move that capture. This does not implement smooth scrolling,
change general CSS capability checks, or make the certificate a layout parity claim.

In scripted mode, available named controls carry a key and use the page's
fixed scripted viewport. Each accepted activation results in its own next
revision; failure in a requested sequence publishes no stdout. Burin
paints directly from that revision's layout, not from a second parse.
Replace snapshot with a numeric port to use the loopback test server that
serves /fixture. Both routes use the same native Zig JS runtime, without
starting a JavaScript engine or subprocess. This is a test runner for trusted
local fixtures, not a general web or untrusted-script browser.

Static mode supports the documented selector/cascade subset, bounded nested
media rules, backgrounds, solid borders, block geometry and viewport scroll.
No general browser window, full CSS, or network beyond controlled loopback.

Burin draws text with outlines from DejaVu Sans Bold. They are in the built program and in
the SVG in `demo/`, and every copy needs [their licence](LICENSE-dejavu.txt).
