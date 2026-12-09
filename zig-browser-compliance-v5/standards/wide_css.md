# Pinned upstream WPT CSS inventory and static-reftest shards

This is an inventory of the **entire** pinned WPT `css/` source tree, and
an executable profile for its narrowly supported static-reftest mode.
It is not an assertion that the engine can execute every inventory row.
The earlier sparse checkout's generated manifest is not the denominator.

## Reproduce

Use the [upstream WPT revision](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/css)
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. The revision archive received
from GitHub codeload in this run was 103 MiB, SHA-256
`cd6ca6615bcf21789bca5e291bb68a5e61eb56b5b05f93c7ea8b48bba0f113`.
Use its extracted directory and a Git checkout with the commit and tree
objects (a sparse checkout is sufficient for the latter). No generated
WPT runner manifest is needed; Python 3 imports that revision's
`SourceFile.manifest_items()` to classify each Git-verified source blob
and enumerate URL variants. Classification does **not** run any fixtures.

    python3 -B wide_css.py \
      --git-tree /path/to/git-wpt --source /path/to/full-wpt \
      --chromium /path/to/pinned/chrome-headless-shell \
      --zig /path/to/zig-styled-browser --svg-rasterizer /usr/bin/inkscape \
      --shard-count 32 --shard-index 0 --jobs 6 \
      --output wide_css_report.json --inventory-output css-inventory.json

Omit all three engine options for inventory only. Optional
`--inventory-output` emits each CSS filepath with its Git SHA and classified
type, and the complete eligible URL set. It is large; the standard report
keeps all executed results and category totals instead.

All eligible tests are deterministically addressable exactly once at a
chosen shard count: `sha256(canonical_wpt_url) mod shard_count`. Use the
same count and increase `--shard-index` for disjoint runs, or use count 1
and index 0 to run the entire **eligible** reftest population. This adapter
uses only exact, SHA-verified UTF-8 HTML fixture bytes; one local test and
leaf reference, `==` or `!=`, no fuzzy metadata, variant URL, network,
script, external resources, linked sheets, or test-driver assumptions.
Chromium reads only the approved bodies through a loopback server with
strict CSP; the native lane consumes the same exact bytes through the
existing pure-Zig styled runtime; Inkscape is a test-only rasterizer.
Chromium's own renderer sandbox is not disabled.

Test/reference equality or inequality is measured **within** each engine,
not by comparing Chromium pixels directly to Burin pixels. Any uniform
side is inconclusive to avoid calling two empty renders a match. The
report separates complete paired matches, explicit native reject reasons,
measured pixel mismatches, errors and out-of-adapter cases. Other WPT
modes (scripted testharness, crash, manual, print and visual) are
inventoried here but not run. There is still a separate broad check to
implement for those modes; don't add them to a pass denominator.

## Baseline inventory

| WPT classifier | Tracked source files | Run variants |
|---|---:|---:|
| Reftest | 26,184 | 26,553 |
| Testharness | 8,306 | 8,412 |
| Crash | 1,269 | 1,269 |
| Manual | 1,150 | 1,150 |
| Print reftest | 420 | 420 |
| Visual | 2,710 | 2,710 |
| Support | 18,795 | 0 |
| **Total** | **58,834** | **40,514** |

Zero missing/unclassified source files. Of 26,553 reftest variants, 4,716
were accepted by this adapter and 21,837 require another scope or mode.

Run the adapter-level safety, source pinning and raster-result checks with
`python3 -B -m unittest wide_css_test` from this directory. A successful
diagnostic command writes a report; it does not mean Chromium or Zig
passed the selected tests. Read the outcome counts (and each case’s
details) independently of the command exit status.

## First reproducible execution

Shard 0 of 32 contained 157 eligible test/reference pairs across 30
top-level CSS directories. Chromium's bounded runner recorded 117 exact
expected relationships, 37 differing relationships, and 3 inconclusive
uniform rasters, with no capture errors. This is not an official Chromium
failure count: the WPT runner, viewport, fonts and preferences can differ
from this static adapter. Zig rejected at least one document on each of
the 157 pairs, so none scored as a paired pass. Both documents were
offered to Zig separately; 183 refusals were UnsupportedProperty, 65
UnsupportedValue, and 26 UnclosedElement, among other reported reasons.
There are 4,559 eligible pairs in the remaining shards.

A positive adapter control, the existing
`css/css-cascade/all-prop-inherit-color.html` reftest, separately passed
both engines with zero differing pixels within each engine. It belongs
to shard 2 and is not part of shard 0's counts.
