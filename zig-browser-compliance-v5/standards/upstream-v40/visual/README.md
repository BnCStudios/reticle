# v40 upstream CSS and Latin visual evidence

## Exact WPT reftests

`upstream_capture.py` verifies each source against Git blob IDs at WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. It runs exact original test **and** reference bytes, unchanged, at 800×600 in pinned Chrome Headless Shell and native standards-body mode. Chromium disables document JavaScript, limits page requests to the current fixture, and receives a restrictive CSP; native renders the exact same bytes from stdin. Native identical-byte replay and receipts are verified. Raw captures are preserved; sheets never invent a missing native side. A stand-alone test-side pixel match is **not** a pair pass when the native reference refuses.

```sh
X=$(find chromium-reference-local -name chrome-headless-shell -type f | head -1)
N=wide-conformance-v40/final/bin/zig-styled-browser
P=wide-conformance-v39/final/bin/zig-styled-browser
python wide-conformance-v40/visual/upstream_capture.py --chromium "$X" --native "$N" \
  --prior "$P" --output wide-conformance-v40/visual/wpt-release
```

The adjacent controls and targeted screenshots are not a suite score. The 608-case cohort replay uses the unchanged sealed 4,716-row roster and existing v39 flex methodology with the final native binary; it reports unsupported separately from mismatch.

## Precomposed Latin page

`latin_capture.py` gives both engines the exact same owned UTF-8 input and uses the same local checksum-pinned Regular/Bold TTF bytes. It checks real native SVG outline IDs against each original scalar in each pinned font cmap, checks fractional size and pen monotonicity, then compares measured ink bounds. The old native binary's exact refusal is preserved. Separate combining, bidi, and emoji guards intentionally refuse without output. This is not generic Unicode shaping or a screenshot-equivalence claim.

```sh
python wide-conformance-v40/visual/latin_capture.py --chromium "$X" --native "$N" \
  --prior "$P" --output wide-conformance-v40/visual/latin-release
```

The frozen Dashboard exact admission log uses the existing seven-mode loopback gate with the same three immutable resources; it is not a screenshot of Dashboard. The original v39 linked CSS voyage is replayed unchanged with the final v40 executable to catch regressions in link geometry, action dispatch or file receipts.

The original WPT source copies travel with the pinned upstream `WPT-LICENSE.md`. The source captures are test data, not a claim of endorsement by their authors.
