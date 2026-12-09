# v56 pinned CSS census and regression evidence

This test-only lane makes no engine edits. Expected corpus: original WPT revision
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, frozen 40,514 CSS variants (26,553
reftests), pinned Chromium Headless Shell. Enumerate original WPT variants with
its own manifest parser and rehash every endpoint against that Git object.
Static eligibility is at most one ordinary == leaf HTML/XHTML reference, no
script, nonstandard metadata, dependency discovery, or outside resources. A
closed exact Ahem stylesheet and font route is the only admitted resource. Both
rendered outputs must be nonuniform; equality is tested *within* each engine,
not across engines. Unsupported CSS/native geometry, reference differences,
and errors are never counted. Exact prior ledger IDs are excluded.

## Run

From the local fixture workspace, with original WPT source and metadata,
Chromium, native browser binaries and pinned inventory installed:

    D="$RELEASE/zig-browser-compliance-v5/standards/goal-css56"
    python "$D/original-census.py" --workspace "$PWD" --output "$D/catalog.json"
    P="$RELEASE/zig-browser-compliance-v5/standards/goal-css55/release-css-progress.json"
    python "$D/original-census.py" --workspace "$PWD" --catalog "$D/catalog.json" --prior "$P" \
      --native "$ENGINE" --include-plain --batch --jobs 4 --output "$D/wide.json.gz"
    python "$D/original-census.py" --workspace "$PWD" --catalog "$D/catalog.json" --prior "$P" \
      --native "$IMMUTABLE_FINAL" --retain "$D/wide.json.gz" --batch --jobs 4 \
      --output "$D/wide-final.json.gz"
    python "$D/retain-render.py" --workspace "$PWD" --release "$RELEASE" \
      --native "$IMMUTABLE_FINAL" --output "$D/retain-immutable.json.gz" --batch --jobs 5

The final historical retention runner maps all 679 previously credited original
render IDs to their archived native profiles (CSSOM/physical testharness
retention is separate). Inkscape batch mode applies the same PNG export settings
as individual rasterization and amortizes fontconfig startup. No new raster
engine or production dependency. The archived renderer proof can be linked to
old Chromium relationships; no new cross-engine run is claimed for history.

For broader coverage comparisons, `summarize.py` distinguishes original
comparisons freshly measured on the v55 baseline from additional passes after
implementation. `compact-evidence.py` keeps every actual two-engine comparison
with hashes plus refusal aggregates without shipping a redundant full catalog.

## Next implementation target

The full original census identifies a coherent layout blocker, not a forecast
of automatic passes. In the wider scan, 825 CSS Break and 190 CSS Multicol
originals already admitted their reference but refused the test at an
unsupported property. Start a real column/fragment tree, separating fragment
geometry from source node identity and paint order. Prove fixed container
height, a bounded column gap, then overflow continuation and force/avoid
breaks against independent Chromium geometry. Do not broaden CSS admission
until the corresponding layout and paint implementation can prove it.
