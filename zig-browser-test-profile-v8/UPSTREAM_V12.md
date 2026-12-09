# Broad upstream conformance inventory and execution

This is deliberately separate from the small regression gate. The default
for `test-upstream` is a coverage diagnostic, not a pass. `-Dstrict=true`
currently fails because the broad corpus is not covered. Do not sum
the lanes, and do not count an indexed, excluded, unsupported, or unrun
fixture as a success.

## Sources and command

- [Web Platform Tests](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32)
  at commit `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
  Provide a Git checkout carrying this commit for canonical blob IDs and
  the extracted full source archive at that same commit for fixture bytes.
- [Test262](https://github.com/tc39/test262/tree/169bb1606b2fa39589677883e833eb5ebf210cd9)
  at commit `169bb1606b2fa39589677883e833eb5ebf210cd9`.
  Provide a complete local Git checkout at that revision.
- Zig 0.17.1, a fresh native ReleaseSafe build, pinned Chromium
  158.0.8127.107 with its normal sandbox, Python 3 with Pillow and
  Inkscape for test-only pixel comparisons. No production dependency changes.

From this directory, use absolute paths:

    zig build test-upstream \
      -Dwpt-git=/path/to/wpt-git -Dwpt-source=/path/to/wpt-source \
      -Dtest262=/path/to/test262 -Dchromium=/path/to/chrome-headless-shell \
      -Dsvg-rasterizer=/usr/bin/inkscape

Raw reports and inventories are under `zig-out/upstream/css-0-of-32/`.
Run the same command with `-Dcss-shard=N` for a disjoint CSS shard (concurrency `-Dcss-jobs=1..8`);
`-Dcss-shards=1` selects every eligible pair and can take substantially
longer. The underlying CSS adapter can be rerun by itself without repeating
the other suites. Optional `-Dwpt-catalog=true` builds the WPT manifest
using the upstream manifest module: this enumerates official variants
but does not execute them. In this run it listed 134,325 variants across
170,196 manifest paths; those variants include WPT's embedded Test262
mirror (not the standalone pin above), manual tests, and special
harnesses. The tracked test-source blob hashes match. The inventory
reports 17 archive-affected vendored tool support files and six
tracked tool paths omitted by the upstream classifier separately.
Use only the expected pinned source tools. Reuse a generated manifest on later shards with `-Dwpt-manifest=/path/to/WPT-MANIFEST.json`.

## What each lane measures

- **HTML:** all 62 files in the pinned upstream `.dat` tree corpus, 1,973
  records accounted. The adapter ran 1,109 inert document-mode cases
  against the upstream projected expectation and real Chromium. Zig
  matched Chromium on 905 and the pinned upstream expectation on 904.
  Chromium matched the expectation on 1,105. The 864 excluded cases,
  including active/scripted markup, context fragments and projections
  the adapter cannot represent, remain listed; no eligible case went
  unrun. See `standards/wide_html.md` in the compliance directory.
- **CSS:** the pinned WPT classifier processes every tracked file in
  `css/`: 58,834 exact blobs, 40,514 listed test variants including
  26,553 reference-test variants. The paired adapter enrolls only
  vetted self-contained, script-free leaf reference tests. It records
  exclusion reasons, deterministic shard selection, both engines'
  statuses, and otherwise eligible but unrun pairs. A pair's pass means
  each engine independently produced the upstream match/mismatch
  relationship. It does **not** imply that their screenshots match one
  another. Shard 0/32 ran 157 pairs across 30 CSS groups. Zig rejected a
  test or reference in every pair. In Chromium, 117 produced the upstream
  relationship, 37 differed in this custom environment, and three were
  inconclusive; those are not official Chromium results. Another 4,559
  eligible pairs await their shards and 21,837 reftest variants are
  outside the adapter.
- **JavaScript:** all 53,832 standalone Test262 paths plus 294 support
  files are indexed. The primitive, structurally restricted adapter
  ran all 399 eligible cases (one mode per case): Chromium matched 399,
  Zig matched 85, reported 295 runtime/feature gaps and 19 mismatches.
  Another 53,433 files sit outside that adapter. It does not run
  Test262's full multi-mode and host setup; see `standards/wide_js_README.md`.
- **Official WPT runner:** the unmodified local smoke invocation again
  failed before any test ran, when the host denied the multiprocessing
  socket. This is an infrastructure blocker, not a test failure or
  coverage. No sandbox was disabled. Inventory-only WPT manifest
  generation does not use the browser test server and is not an official
  test execution.

An honest next release gate is to increase executed eligible variants,
then widen the harness (especially fragments, CSS harness DOM APIs and
ECMAScript semantics) and unlock official WPT infrastructure in an
approved environment. Do not convert adapter-excluded files into passes.
