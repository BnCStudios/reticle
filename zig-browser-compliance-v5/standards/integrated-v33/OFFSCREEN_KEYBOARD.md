# Sequential focus outside the viewport

The explicit `--owned-keyboard-scroll` profile uses the shipped local-journey
command protocol. It requires `--owned-scroll`, passive digest-pinned local
routes, the audited font, and simple, nonoverlapping, integral direct-body
links. It does not relax `--owned-keyboard`, the non-scrolling profile.

The focus roster is built from document-coordinate links, independently of
the viewport-clipped action map. Tab or Shift+Tab preserves the offset for a
fully visible link, aligns a partially clipped link with the nearest edge,
and centers a completely offscreen link (subject to the root scroll range).
The current focus, SVG outline, visible action map, and new root offset are
one commit. Geometry-changing focus styles and unsupported taller-than-view
focus targets fail without replacing the existing revision. An offscreen link
is never accepted as a coordinate or semantic action. Enter acts on the
currently trusted keyboard focus and the same pinned route policy.

Validate with a pinned sandboxed Chromium and the prior and current shipping
CLIs. The fixture serves only its authored passive HTML and CSS on loopback.

```sh
python3 offscreen_keyboard_journey.py \
  --chromium /path/to/pinned/chrome-headless-shell \
  --font-regular /path/to/pinned/NotoSans-Regular.ttf \
  --baseline /path/to/pre-change/zig-styled-browser \
  --native /path/to/candidate/zig-styled-browser \
  --output /path/to/new/receipt.json
```

The fixture also covers manual scroll, Back and Forward, stale command
atomicity, and the absence of extra requests during focus changes. It does
not claim nested scrollports, resize while in the scrolling keyboard profile,
scripts, forms, or first-frame/compliance score credit.
