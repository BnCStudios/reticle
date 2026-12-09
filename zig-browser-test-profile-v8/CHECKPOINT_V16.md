# Zig browser checkpoint 16: HTML fragments, CSS values, and JavaScript parsing

This source package preserves the checkpoint-15 denominators and lists new
coverage separately. The reference is the same pinned Chromium Headless
Shell 158.0.8127.107. The engine remains pure Zig. Chromium, Python and
Inkscape are test-only.

## HTML

The bounded HTML tree builder accepts fragment contexts, including table
insertion, SVG/MathML integration, raw text, RCDATA and plaintext. Of 206
pinned fragment records, 174 were eligible. Zig matched **172/174 Chromium
results** and **174/174 upstream expectations**. All 172 cases where the
references agreed passed against both. The two reference disagreements
are recorded in the [fragment notes](../zig-browser-html-oracle-v6/FRAGMENTS_V16.md).
The 32 excluded fragment records and live DOM insertion remain outside
the score. The previous document denominator stayed at **1,107/1,109**
against Chromium, with the existing four-way source/reference split
documented separately.

## CSS

The exact same CSS variable category improved **88 → 98 of 128** static upstream pairs. Both previous differences closed; all 10 recoveries were freshly replayed in Chromium and Zig. The 30 unsupported pairs remain visible.

The native cascade represents conditional CDO tokens without mistaking
their contents for a separate importance delimiter. It also recognizes
opaque numeric `rgb()` and `rgba()` forms and handles a narrow set of invalid
declarations while preserving earlier valid values. The [CSS notes](../zig-browser-compliance-v5/standards/CSS_V16.md)
separate exact WPT pair results from derived RGB assertions and authored
controls. Reftests score whether each engine matches its own reference
image, not whether Zig and Chromium rasterize identical pixels.

The frozen 4,716-pair CSS inventory is the same as checkpoint 15. This
batch selects complete numeric shards by hashed WPT URL, independent of
case outcomes; its outputs keep unsupported, mismatching and inconclusive
cases. Initial baselines for those shards are coverage, not fixes. Native
replays of those same shards compare against the unchanged Chromium
records, and every new paired pass is rechecked in both engines.

## JavaScript

Pure Zig gained scoped JavaScript lexical grammar, declaration behavior,
and a parse/setup/runtime distinction. On the unchanged non-strict
primitive adapter, exact matches increased **330 → 384 of 399** with no
lost passes; the remaining 15 cases involve BigInt. See
[JavaScript notes](../zig-browser-compliance-v5/standards/JS_LEXICAL_V16.md).
The separate phase-aware profile runs independent global script realms
and scores strict and non-strict modes separately: **384/399** non-strict
and **381/396** strict. All 92 parse-negative and both runtime-negative
cases match phase as well as error in each applicable mode. It is not code
coverage over every ES strict-mode rule or a run of the full upstream
Test262 harness.

## Reproduce the test profiles

Start with [UPSTREAM_V12.md](UPSTREAM_V12.md) for test input pins.
`zig build test-upstream` keeps the original three lanes and supports a
checkpoint-15 report directory for `-Dupstream-baseline`.

- `zig build test-html-fragments -Dwpt-git=... -Dwpt-source=... -Dchromium=...`.
  Without `-Dstrict=true`, only exact documented reference splits that
  match at least one reference can coexist with a passing diagnostic.
- `zig build test-test262-modes -Dtest262=... -Dchromium=...`. Requires
  exact error phase as well as name for negatives. `-Dstrict=true` fails
  if any enrolled case-mode is unresolved.
- `zig build test-css-shards -Dwpt-git=... -Dwpt-source=... -Dchromium=...
  -Dsvg-rasterizer=... -Dcss-sealed-inventory=... -Dstyled-candidate=...
  -Dcss-shard-list=1,2,3,4,5 -Dcss-shard-output=...`. Use the exact
  checkpoint-15 inventory bytes or regenerate them from the original
  pinned upstream profile; the adapter checks the hash and Git blobs.
  Each shard report is immutable. Use `wide_css_replay_v16.py` for a
  same-case native candidate delta with frozen Chromium evidence.

The existing four-revision stable-ID, hit-test and Burin geometry report is
byte-for-byte unchanged after the new CSS and JS production code. The
extended profile completed with its existing incomplete scope.

The official full WPT runner was not run; a catalog entry is not an
executed test. No overall HTML/CSS/JavaScript compliance percentage or
Chromium equivalence is claimed.


## Measured wider CSS coverage

Shards 0, 1, 2, 3, 4, 5/32 covered **889 of 4,716** eligible
static pairs. The wider candidate scored **26**
paired reference matches; 861 native cases were unsupported,
2 native cases had different rasters, and 3,827 eligible
pairs from other shards were not run by this checkpoint. These overlap the
variable category and are not additive. CSS shard zero moved from
5 to 5 on the same
157 previously enrolled cases.
