# CSSOM v86: container declarations and contextual font values

The scoped native CSSOM adapters in this lane do not enable rendering features.
The inventory remains the full **40,514** pinned CSS WPT variants at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. The machine-readable ledger records
complete newly scored originals and their full assertion results. Authored
controls, incomplete original variants, and previously counted IDs never
increase this lane's numerator. This round adds **15 original variants**
(**490 assertions**), twelve from changed native behavior and three from
first-time measurements of existing behavior. Its cumulative count is
**2,591 / 40,514 (6.3953%)** before adding any independent CSS reftest results.

- The specified and computed container declaration adapters recognize
  `container-name`, `container-type`, and `container` independently of layout.
  Names preserve case, order, duplicates, and bounded escapes; reserved words
  fail syntax validation. Type flags are individually validated and emitted
  in canonical order. The shorthand owns both longhands and omits the initial
  `normal` type. Parsing a type such as `anchored` or `scroll-state` here
  does not implement its dependent at-rule or renderer behavior.
- Computed `line-height` distinguishes inherited unitless factors from
  declaration-time lengths. A unitless parent factor uses the child's font;
  a parent's length or percentage freezes against the parent's font. Typed
  math can resolve definite witnessed query widths, without inventing a
  geometry basis. Pure fractional percentages use the measured Chromium
  CSSOM truncation (with or without `calc()`); a mixed length/percentage
  expression preserves its percentage fraction even with a zero-length
  term. This compatibility behavior is isolated from the renderer.
- Native `font-stretch` retains specified keywords and percentage math and
  computes to canonical percentages, including contextual `sign()` uses
  and inherited computed values. This stock browser does not yet expose
  `font-width`; its combined alias WPT cannot be credited.
- Computed `aspect-ratio` accepts the `auto` component before or after a
  complete ratio, and `initial-letter` computes the keyword-first form.
  These no longer depend on the original author's word order. Specified
  `place-content` serializes the implicit first-baseline counterpart
  `start`; the whole fixture still disagrees with Chromium on draft
  last-baseline cases and is not credited.

The CSSOM harness accepts the audited, hash-pinned container helper only for
those three declaration properties and checks its guarded CSS.supports path
in both engines. It admits an otherwise unused empty `#scratch` sibling only
in a proven two-element tree and a small list of independent computed
properties. Invalid-only claims still require positive witnesses for every
property tested; unrelated approvals never weaken this requirement.
The arbitrary CSS/JS fixture language remains excluded. Chromium runs
unchanged originals with a strict CSP and an exact resource allowlist.

The original line-height file is intentionally **not scored**: at 40px font
size, both engines produce `0px` and `54.8px` for its direct `0.5%` and
`137.5%`, while the pinned fixture expects `0.2px` and `55px`. The other
thirteen original assertions match their own expectations in both engines.
There are also 45 authored CLI-to-Chromium comparisons and 92 Zig unit tests.

## Reproduce

With the pinned workspace/corpora at `W`, release checkout at `R`, prior
v85 ledger at `OLD`, and a scratch output directory at `OUT`:

```sh
S="$R/zig-browser-compliance-v5/standards"
G="$S/goal-css86"
export ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global" PYTHONDONTWRITEBYTECODE=1
CHROMIUM="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
bash "$G/build-cssom.sh" "$W" "$R" "$OUT/probes"
python3 -B "$G/test-helper-matrix.py"
python3 -B "$G/verify-typed-controls.py" --specified "$OUT/probes/specified" \
  --computed "$OUT/probes/computed" --chromium "$CHROMIUM" --output "$OUT/typed-controls.json"
python3 -B "$G/replay-closed-cssom.py" --standards "$S" --corpus-root "$W" \
  --ledger "$OLD" --specified "$OUT/probes/specified" --computed "$OUT/probes/computed" \
  --chromium "$CHROMIUM" --output "$OUT" --pick "$G/whole-original-roster.txt" --measure-native-gaps
```

Use the exact v85 native binaries and `--native-only` on that same whole
roster for attribution. Both binaries can also replay the previously credited,
closed envelope with `--retain-within --native-only`; this is an unchanged
native observation check, not a fresh stock rerun of the entire ledger.
