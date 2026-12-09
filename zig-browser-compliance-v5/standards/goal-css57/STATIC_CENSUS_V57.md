# v57 stock CSS replay and retention
Original WPT pin 87fa1c988337be8a0629c8f78d7a89c8d29d8c32, 40,514
CSS variants (26,553 reftests), and pinned Chromium 158.0.8127.107.
The static corpus now accounts for 13,046 closed, one-leaf original
reftests instead of 12,537: 434 additional original fuzzy metadata
cases where strict equality proves the expected relationship (both
minimum error values are zero; no tolerance used), and 75 original
inequality cases. On an inequality case, renderer and Chromium must
also produce identical RGB on the **same** endpoint so an unrelated
rendering disagreement cannot manufacture a positive inequality.

Every original route is blob and SHA-256 verified, exact original
MIME, script-free and CSP-contained, and the only permitted dependency
is the pinned Ahem font pair. Unrun, refused and inconclusive are not
passes. If the ordinary comparator refuses homogeneous frames, a
separate no-fuzzy equality witness permits only a fully opaque,
byte-identical non-default chromatic viewport in all four frames
(native test/reference and Chromium test/reference). White blanks,
achromatic or near-neutral pixels, partial buffers, transparent
colors, and mismatched engine outputs remain inconclusive. The seal
reconstructs the expected RGB digest from the attested viewport and
RGBA color.

Example from the public WPT fixture workspace, with `RELEASE`
representing checked v56 predecessor source and the v57 scripts in
one directory:

    python static-census.py --workspace "$PWD" --release "$RELEASE" --output catalog.json
    python static-census.py --workspace "$PWD" --release "$RELEASE" --catalog catalog.json \
      --prior "$RELEASE/zig-browser-compliance-v5/standards/goal-css56/release-css-progress.json" \
      --native "$FINAL" --include-plain --font-plain --batch --jobs 4 --output final-wide.json.gz
    python retain-render.py --workspace "$PWD" --release "$RELEASE" --native "$FINAL" \
      --batch --jobs 4 --output render-retention.json.gz
    python test-static-census.py

Use `--prefix css/css-conditional/` to run a family, or
`--preflight-only` then `--preflight-report` to save exact renderer
admission separately. The preflight is binary- and fixture-bound and
never credited. `--chromium-all-admissions` additionally characterizes
pairs the native renderer failed, without any scoring difference.
`retain-render.py` preserves every original v56 render observation
using its actual archived profile. CSSOM retention and the original
absolute length testharness use the separate typed adapters.

`seal-css-progress.py` requires the hash of the final renderer for
each new render relation, the exact CSSOM binary for each new original
testharness witness, exact inherited replay of the v56 set, and the
official original WPT path/reference metadata. It deducts any
overlap before reporting a unique whole-inventory count.
