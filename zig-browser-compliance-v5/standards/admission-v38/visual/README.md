# v38 static linked stylesheet / proof

The same original HTML and stylesheet bytes go to a local native HTTP server and Chromium's offline request router. No live destination receives a request. Each HTML document pins its sole linked stylesheet with SHA-384 SRI. Both engines use the same checksum-verified local Noto Sans Regular/Bold font bytes. The native process must replay twice with identical receipt, diagnostics and response bytes.

Cases separate four things: static proof that the exact Bootstrap `abbr[title]` rule cannot match; reachable or lexically ambiguous markup that must not be skipped; RGB custom-property colors; and a bounded actual painted underline on an ordinary paragraph leaf. The underline proof compares rendered frames with the same linked CSS set to `none`, and separately tests a glyph whose outline crosses the stroke. A real anchor remains a separate observation; an underlined paragraph is not evidence of link behavior. The Latin page is an independent observation, not a claim that the registered-face extension has reached the production page route.

```sh
X=$(find chromium-reference-local -name chrome-headless-shell -type f | head -1)
python zig-browser-compliance-v5/standards/admission-v38/visual/linked_proof.py --chromium "$X" \
  --native wide-conformance-v38/final/bin/zig-styled-browser \
  --output wide-conformance-v38/visual/release
```

The exact Dashboard replay reuses the three unchanged, checksum-pinned resources and makes seven mode/motion runs using the existing `zig-browser-compliance-v5/standards/production-v35/dashboard_cutoff.py`. Its admission delta is separate from the authored showcase. A native refusal with no output is labeled; nothing is substituted for a missing native frame.

The two Bootstrap CSS row excerpts are reproduced from the pinned 5.3 Dashboard relay stylesheet with SHA-256 `9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d`. The visual fixture and supporting layout are original. No Bootstrap page assets, site connection, or author-provided font files are bundled.

Independent release artifact checks:

```sh
python zig-browser-compliance-v5/standards/admission-v38/visual/verify_release.py \
  wide-conformance-v38/visual/release wide-conformance-v38/final/bin/zig-styled-browser
```
