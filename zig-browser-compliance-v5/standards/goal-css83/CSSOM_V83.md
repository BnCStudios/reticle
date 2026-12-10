# Typed CSSOM units, placement and closed helper matrices

**24 additional complete original variants, 676 original helper assertions.**
The score is **2,524 / 40,514 (6.23%)** from the same pinned WPT inventory,
not CSS specifications complete or render parity. Seventeen are native
implementation wins; seven newly measure behavior the exact v82 probes already
implemented. Source IDs, whole-source Git blobs, SHA-256s, and full results are
in the ledger and paired gzip reports. No WPT sources are vendored.

## Implementation

* Definite inline-size container ancestry feeds the existing typed context
  calculator for counters, feature-tag integers, border-image values, flex,
  tab-size, zoom, and easing. The path only reads eligible authored positive
  pixel widths, uses the nearest eligible ancestor, and refuses unproved setup
  rather than inventing a container size. Sign compares typed angles as well
  as lengths and numbers. Mixed dimensions are invalid.
* Flex computes each shorthand field; logical maximum sizes preserve
  unresolved percentages; tab-size computes distinct lengths and counts.
  Zoom preserves numeric/percentage distinctions, font features clamp
  computed integer ranges, and easing resolves witnessed sibling math.
  Border-image math admits bounded CSS Syntax EOF function recovery only
  when the recovered typed value is valid.
* Grid placement computes three shorthands and four longhands, including
  named-line defaults, computed integer math, case-sensitive names, and a
  bounded leading escaped digit. The span keyword stays outside the grouped
  integer/name operands, as required by [CSS Grid](https://www.w3.org/TR/css-grid-1/#line-placement).
  No Grid layout, CSSOM DOM binding, or frame parity is claimed.

## Evidence integrity

The uncredited CSS HTML testharness pass admitted 312 originally manifested
variants (218 specified, 94 computed). All original inputs are checked
against exact Git bytes. 147 had complete native assertions; 24 additionally
passed every exact Chromium assertion under the existing score controls.
Each invalid-only property needs a separate accepted value on both engines.
Observer checks include full ordered harness names, verified exact
fixture/helper loads, and passing and deliberately failing controls.

The new finite projection accepts literal arrays, bounded for-of loops,
binding-only local functions, primitive string concatenation/templates, and
explicit undefined equality branches. It does not run those JavaScript
programs to obtain the native results. Chromium still runs the exact
original script in a fresh sandbox with exact loopback routes and CSP.
Computed sibling relations come from parsing the original HTML, not from
expected results. Mixed computed cases are admitted only for independent
logical insets and Grid placement, where a test's setter overwrites all
fields of its own getter. The pinned two-argument invalid helper's extra
arguments are ignored only if they are verified primitive strings.

All 752 retained older originals in the expanded closed envelope (7,296
native calls) remained complete with identical before/after observations.
This is not fresh Chromium replay of earlier credits. Native ReleaseSafe
module suites pass (80 computed, 60 values, with overlap) and authored
matrix parser controls pass. No authored test adds official score credit.

## Reproduction

Use the same pinned corpus, Chromium and Zig installations. From the
workspace holding those dependencies, set `R` to the exact candidate
checkout and `OUT` to an existing scratch directory.

```sh
W="$PWD"
S="$R/zig-browser-compliance-v5/standards"
G="$S/goal-css83"
export ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global" PYTHONDONTWRITEBYTECODE=1
CHROMIUM="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
bash "$G/build-cssom.sh" "$W" "$R" "$OUT/probes"
python3 -B "$G/test-helper-matrix.py"
python3 -B "$G/replay-closed-cssom.py" --standards "$S" --corpus-root "$W" \
  --ledger "$S/goal-css82/release-css-progress.json" \
  --specified "$OUT/probes/specified" --computed "$OUT/probes/computed" \
  --chromium "$CHROMIUM" --output "$OUT" --pick "$G/exact-new-ids.txt"
```

Omit `--pick` for the full discovery scope; add `--measure-native-gaps` to
check Chromium on native-incomplete originals. Against the exact v82 adapter
add `--native-only` for attribution. Use `seal-round.py` to compare the full
uncredited baseline observations to a dual-engine pass. For historical
retention add `--native-only --retain-within` to each exact adapter rerun,
then use `seal-retention.py`. All runs require the exact previous ledger.
