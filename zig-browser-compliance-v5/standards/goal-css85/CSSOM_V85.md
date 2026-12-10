# CSSOM v85: gap decorations and corner geometry

This checkpoint measures stock Chromium Headless Shell 158.0.8127.107 against
the pure Zig specified and computed CSSOM probes on original WPT at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. The full CSS inventory has 40,514
variants. An individual fixture contributes at most one official pass, not
one per assertion. Previously verified IDs remain in the denominator and
ledger. The stage's new IDs, fixture hashes, prior native observations and
new native/stock results are recorded beside this file.

**35 newly implemented whole original variants**, with **1,142 harness
assertions** (23 specified fixtures and 12 computed). The CSSOM-only score
is **2,576 / 40,514 (6.36%)**, versus 2,541 before this pass. The 793
previously credited fixtures reachable inside the closed envelope retained
all 8,333 identical raw native observations; this was a separate native-only
regression check, not a recertification of the full baseline. The native
computed module (including its imported specified tests) passed 87 tests.
Any independent renderer/reftest changes are outside this CSSOM ledger.

## Changes

* Gap decoration longhands and shorthands now parse typed ordered lists for
  row rules, column rules and the bidirectional rule shorthand. Fixed and
  automatic repeat lists use bounded structure, with one automatic repeater
  maximum, independent component types, duplicate-component rejection, and
  canonical serialization. Specified widths use symbolic length math;
  computed widths handle relative units, finite repeat counts, and clamp
  computed negative sizes. Colors use the existing native CSS color
  resolver, including inherited current color, relative colors and mixing.
* Gap rule inset syntax models the cap and junction start/end components.
  Single values expand and compact, unequal pairs retain direction,
  percentages stay symbolic, and supported relative units resolve from the
  actual fixture context. Break, visibility and overlap values are typed
  independently of paint.
* Corner-shape has longhand, pair and four-corner forms with canonical
  `superellipse()` parsing and computed interpolation parameters (not
  interpolation itself). Border-shape has independently typed basic shapes
  and geometry boxes; newer draft corner-radius keywords remain uncredited.
  Specified zoom preserves the number/percentage type and normalizes syntax
  without inventing changes to renderer magnification.

The replay can project closed gap computed assertions with multiple queried
property names only after an explicit self-overwrite and component isolation
check, and it supplies only source-backed eligible styles. An extra pinned
helper is allowed for gap originals; the matrix does not execute it in
native. One stray closing tag is admitted only when the actual HTML5 tree
proves the exact expected sole target. Invalid-only fixtures need a separate
positive coverage control for **each** property; unsupported declarations
are not counted as successful rejection. The candidate never executes
original JavaScript itself. Chromium executes each unmodified original in a
fresh sandboxed profile with exact resource routes and a restrictive CSP.

## Limits and reproduction

These are CSSOM semantics, not gap paint, border geometry painting, DOM
bindings, interaction or site-level render claims. Original border-shape
positive fixtures and the layer-sensitive background blend-mode computed
fixture differ in stock Chromium, so they are not credited. The original
corner-shape positive file uses a distinct shorthand expansion helper; its
computed and negative fixtures are the ones covered here.

Let `R` point at the candidate checkout, `W` to the existing pinned corpus,
Zig and Chromium installation, `OLD` at the v84 committed CSS ledger, and
`OUT` at an existing scratch output directory:

```sh
S="$R/zig-browser-compliance-v5/standards"
G="$S/goal-css85"
export ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global" PYTHONDONTWRITEBYTECODE=1
CHROMIUM="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
bash "$G/build-cssom.sh" "$W" "$R" "$OUT/probes"
python3 -B "$G/test-helper-matrix.py"
python3 -B "$G/replay-closed-cssom.py" --standards "$S" --corpus-root "$W" \
  --ledger "$OLD" --specified "$OUT/probes/specified" --computed "$OUT/probes/computed" \
  --chromium "$CHROMIUM" --output "$OUT" --pick "$G/exact-new-ids.txt"
```

To attribute behavior, run the same closed projection against the exact v84
native probes with `--native-only`, then seal against the candidate with
`seal-round.py`. Compare raw observations on both native versions with
`--retain-within --native-only` and `seal-retention.py`. `--discover`
measures a larger roster while preserving closed-envelope refusals.
