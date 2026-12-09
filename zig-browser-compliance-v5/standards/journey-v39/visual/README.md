# Field Notes: paired local navigation and responsive flex cards

This fixture hosts its own small HTML/CSS on an ephemeral IPv4 loopback server. Each page links to one SHA-384 SRI-pinned stylesheet. Chromium and Zig receive the exact same document and CSS source bytes. All browser page requests outside the local fixture are intercepted and rejected. Fonts are explicit checksum-pinned local Noto Sans Regular/Bold files; those bytes are not bundled.

The 452px view wraps three linked cards onto two lines. The 704px view fits all cards on one line. Real Chromium pointer input opens West crossing (root-relative href) at 452px and East ridge (document-relative href) at 704px, then browser Back and Forward restore earlier screenshots. At 452px, native uses the same pointer coordinates as Chromium and a click in the gap navigates neither; at 704px, native instead uses the corresponding action-map ID. It verifies the exact outgoing GET sequences, action rectangles, SVG fills, selected pixels, Back/Forward restoration, and stale revision rejection without any network I/O. The screenshot comparison is selected geometry and pixels, not visual identity with Chromium.

```sh
X=$(find chromium-reference-local -name chrome-headless-shell -type f | head -1)
python zig-browser-compliance-v5/standards/journey-v39/visual/linked_nav.py --chromium "$X" \
  --native wide-conformance-v39/final/bin/zig-styled-browser \
  --output wide-conformance-v39/visual/release
```

The contact sheet labels actual Chrome Headless Shell screenshot captures and actual Inkscape rasterizations of native SVG. It contains four matched story frames at each viewport. The JSON separately records Chromium request behavior and the native revision protocol.

Independent evidence verification:

```sh
python zig-browser-compliance-v5/standards/journey-v39/visual/verify_release.py wide-conformance-v39/visual/release \
  wide-conformance-v39/final/bin/zig-styled-browser
```

Build and exercise the self-contained interactive replay (optional, no browser engine embedded):

```sh
python wide-conformance-v39/visual/make_viewer.py wide-conformance-v39/visual/release \
  wide-conformance-v39/visual/release/navigation-viewer.html
python wide-conformance-v39/visual/test_viewer.py "$X" wide-conformance-v39/visual/release/navigation-viewer.html
```

The viewer embeds only the verified PNGs and tiny request/capture metadata. Its step and viewport controls do not navigate the network. The hit outlines can be toggled and were generated only after matched linked hit rectangles were verified.
