# Checkpoint 48: 10% of pinned Test262

| Suite | Verified whole originals | Full pinned inventory | Verified |
|---|---:|---:|---:|
| Test262 JavaScript | 5,386 | 53,832 standalone files | 10.0052% |
| WPT CSS | 569 | 40,514 variants | 1.4045% |

JavaScript is up **1,765** from the last published 3,621. The same
ReleaseSafe harness reverified all 5,018 prior staged passes in 9,976
required modes, plus another 368 distinct complete original files.
It adds real class constructors, prototypes and static methods, parameter
patterns and defaults, iteration/destructuring, collection operations,
Object methods and JSON serialization/parsing with revivers. Four newly
verified harness self-tests are not credited. Future or unsupported
modes, distinct IDs with only partial mode results, and other unverified
files are not counted as passes.

CSS is up **141**, preserving the previous 428 IDs. The union contains
191 previously verified render variants, 268 specified-value variants
(+31), 89 additional computed-value variants, and 21 additional color
variants (24 paired, of which 3 already qualify in the specified lane).
The new CSS tests verify basic-shape serialization, real computed contexts,
and color parsing, canonicalization and mix expressions. They do **not**
claim that these capabilities are all wired into document styling and
painting. 3,483 more verified CSS variants are needed to reach 10%.
The HTML score is unchanged and was not rerun for this checkpoint.

## Reproduce

Use Zig 0.17.1 and the pinned Chromium Headless Shell 158.0.8127.107
(SHA-256 `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`).
The test drivers use local checkouts of upstream source and local Chromium
only. Test262 revision: `169bb1606b2fa39589677883e833eb5ebf210cd9`.
CSS WPT revision: `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
The unchanged reference test source and official helpers are validated
against the pinned Git blobs before running. Closed admission gates
remain in force, and unsupported behavior stays out of the score.

- From `zig-browser-compliance-v5/standards`, build the Test262 target
  with `zig build -Doptimize=ReleaseSafe`; run the reports and union
  in `goal-v48/`. `release-js-progress.json` indexes the counted
  source reports, and `release-js-retention.json` documents the same-build
  replay. Run the Zig native unit suite from the JS core using
  `zig test src/vm.zig -OReleaseSafe` (154 passed).
- From `zig-browser-style`, run
  `zig build test-cssom test-cssom-computed test-cssom-color cssom-probe cssom-computed-probe cssom-color-probe -Doptimize=ReleaseSafe`
  (66 native test invocations passed). The independent rendering lane is
  unchanged. Exact CSS reporters in `goal-css47/` and `goal-css48/`
  produce the files listed by `release-css-progress.json`, including
  complete original Chromium fixture results and native serialization
  round-trip checks.
- The conformance tools are development-only. The production changes
  introduce no C or other external runtime dependency.
