# Checkpoint 49: CSS clears 1.5%; JavaScript holds 10%

| Suite | Verified whole originals | Full pinned inventory | Verified |
|---|---:|---:|---:|
| Test262 JavaScript, excluding all harness self-tests | 5,384 | 53,832 standalone files | 10.0015% |
| WPT CSS | 608 | 40,514 variants | 1.5007% |

JavaScript remains above 10% on the unchanged native Checkpoint 48
source, even after excluding all 13 verified harness self-tests. The
expanded pinned replay ledger has 5,397 verified files when those tests
are included. The original all-mode observations, exclusion ledger,
and native identifier are in `standards/goal-v48/release-js-progress-no-harness.json`
under `zig-browser-compliance-v5`.

CSS grew by 39 distinct variants over Checkpoint 48, or 180 since
Checkpoint 47. Its expanded, pure Zig computed-style implementation
adds typed logical and physical shorthands, grid-line placement, border
radii, scroll spacing, animation ranges, overflow axis coupling,
and ordered declarations. The 24 standalone and 15 ordered-declaration
fixtures ran complete and unchanged against Chromium. The ordered tests
passed with both the preceding specified declarations and the official
helper's real post-roundtrip state. The pinned native CSSOM build passed
51 unit checks. The specified style replay also stayed at 268 complete
whole variants.

This adds measured computed-value coverage, not equivalent grid painting
or arbitrary layout. A narrow containing-width branch requires explicit,
supported containing-block geometry. It does not invent a reference
width. The 191 prior render variants were not rerun; no paint changes
are in this checkpoint. HTML remains unchanged. CSS still needs 3,444
verified variants to hit 10%.

The pins, runtime toolchain and shell checksum are unchanged from
[Checkpoint 48](CHECKPOINT_V48.md). Use the `cssom-computed-probe` and
`test-cssom-computed` Zig targets. The exact ordered runner, both Chromium
and native observations, and union verifier are in
`zig-browser-compliance-v5/standards/goal-css49/`. No new runtime dependency.
