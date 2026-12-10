# CSSOM generated values, fonts, overflow and environment fallback

**17 newly implemented whole original WPT variants, 361 original helper
assertions.** The CSSOM-only additions raise the predecessor ledger from 2,524
to **2,541 / 40,514 (6.27%)**. Any separately verified raster additions are
outside this ledger. These percentages do not measure all CSS capabilities.

* Typed quote pairs, markers, anonymous counter styles, counter-generated
  text, alternative text, and list marker image values share a bounded
  resource-free declaration serializer. Computed generated images handle
  canonical gradients and explicit absolute URL serialization without fetching.
* Font shorthand validates mutually exclusive fields, and font-variant
  canonicalizes installed independent feature sets. Platform/system-font
  serialization still requires the host metrics path.
* A quoted text-overflow marker computes as a string, not a parsed keyword.
  Existing invalid and over-arity rules are retained. Specified relative
  alpha preserves a direct custom property argument; the existing computed
  resolver owns the substitution and still needs the actual variable value.
* Computed margin env() resolves known safe-area scalars from explicit
  viewport input; adding indices to scalars selects the fallback. Missing
  inputs and unresolved substitutions remain bounded. The replay measures
  all four safe-area paddings on the pinned sandboxed 1280×720 desktop
  Chromium before supplying them to the native probe; this is not an assumed
  all-device zero inset.

The uncredited fixture census selected 297 closed variants (215 specified,
82 computed). Of those, 144 were native-complete and 17 completed all exact
original testharness assertions with the pinned Chromium. Each byte-verified
original runs only with pinned helper scripts, bounded exact-route loopback
admission and CSP. The matrix parser can independently project literal
template escapes, a fixed optional-argument default, and a bounded string
conditional without executing original JavaScript on the native side.
CSSOM image strings accept only the original synthetic example URL spellings
within the verifier; its Chromium route still blocks any image request.
Browser-side bounded conditions and deliberate false controls are unchanged.

776 earlier closed variants reached 7,972 unchanged native observations with
all assertions still complete. This is not fresh Chromium retention of the
older ledger. The native computed and specified module suites passed all 85
and 63 assertions, respectively (overlapping unit suites, no score credit).

## Deliberate non-credits

Pinned Chromium serializes explicit outline in color/style/width order,
not the width/style/color order expected by the pinned WPT original. The
bounded explicit outline CSSOM path follows the measured browser order;
outline paint and context-derived shorthand components remain separate.
The generated-content computed original also diverges on quote/string
ordering in Chromium and is not newly claimed. The separate diagnostic
records the original's Chromium mismatch and two remaining native gradient
differences. Stock Chromium does not expose quotes match-parent in this
reference version, so the whole quotes valid/computed files are uncredited.

## Reproduction

Use the existing pinned corpus, Chromium and Zig installs. Let `R` refer to
the exact candidate checkout, and `OUT` to an existing scratch directory.

```sh
W="$PWD"
S="$R/zig-browser-compliance-v5/standards"
G="$S/goal-css84"
export ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global" PYTHONDONTWRITEBYTECODE=1
CHROMIUM="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
bash "$G/build-cssom.sh" "$W" "$R" "$OUT/probes"
python3 -B "$G/test-helper-matrix.py"
python3 -B "$G/replay-closed-cssom.py" --standards "$S" --corpus-root "$W" \
  --ledger "$S/goal-css83/release-css-progress.json" \
  --specified "$OUT/probes/specified" --computed "$OUT/probes/computed" \
  --chromium "$CHROMIUM" --output "$OUT" --pick "$G/exact-new-ids.txt"
```

Omit `--pick` for the full scoped discovery. For attribution use exact v83
probes and the flags `--native-only --baseline-context`, then seal with
`seal-round.py`. For historical comparison use `--retain-within` and native-only
on both probes, and seal with `seal-retention.py`.
