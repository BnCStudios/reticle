# Physical inset computed values and a full closed CSSOM discovery pass

In the static-target computed CSSOM adapter, the physical property names
`top`, `right`, `bottom`, and `left` now reach the existing typed inset
longhand evaluator. It preserves signed percentages and mixed symbolic
length-percentage math, resolves font-relative lengths against the target's
computed font, and handles the CSS-wide computed cascade. Non-static
positioning still requires layout-derived results that this profile explicitly
refuses. This is not a positioned layout, paint, or product DOM API result.

The closed replay screened all uncredited CSS HTML testharness source files
from the pinned 40,514-variant CSS roster. It checked direct literal helper
calls only, required single ordinary original variants and admitted one
computed property per document to avoid assuming mixed declaration state.
Original inputs are byte/hash checked against the official Git blobs. It uses
the pinned testharness and helper scripts, sandboxed pinned Chromium with a
loopback exact-route allowlist, CSP, strict ordered harness names, and separate
deliberate false controls. Native evaluates the assertions via the normal
computed and specified CLI adapters, including serialization roundtrips.

* **Four new implementation wins**: the four original physical inset computed
  tests, all 20 assertions; all four were unsupported on the exact previous
  native source. Each now passes in both engines.
* **Six newly measured existing behaviors**: the original `inset` computed
  fixture and five invalid-value grammar fixtures. Each invalid-only fixture
  needed a separately verified accepted value for its property in both
  engines. Nine otherwise matching invalid-only fixtures were withheld because
  their positive valid-property controls failed in stock Chromium.
* Of 266 uncredited exact originals admitted to the envelope, 125 reached a
  complete native result; 10 met both engines and all credit gates. The other
  141 stayed native-incomplete. No partial, unsupported, or Chromium-divergent
  fixtures were scored.
* The native-only retention replay exercised 6,851 assertions from 738 already
  credited originals within this same closed envelope, with identical native
  observations before and after. Of those, 737 met the fresh-target adapter's
  complete threshold both times and one historical variant remained
  identically incomplete; its prior credit is not newly reassessed here.
  This diagnostic is not a fresh Chromium rerun of the historical ledger.

The ledger adds 10 to 2,490: **2,500 / 40,514 (6.17%)**. This is pinned WPT
variant coverage, not a fraction of completed CSS specifications. Exact case
source hashes, complete witness outcomes, and base/candidate observations are
retained. No source fixtures are copied into this directory.

## Reproduce

Use the project's existing Zig 0.17.1, corpus and Chromium installation. From
the workspace holding those dependencies, set `R` to the exact candidate
checkout and `OUT` to an existing scratch directory. In the original proof
environment, the fixed Chromium binary is identified by the score ledger hash.

```sh
W="$PWD"
S="$R/zig-browser-compliance-v5/standards"
G="$S/goal-css82"
export ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global" PYTHONDONTWRITEBYTECODE=1
CHROMIUM="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
bash "$G/build-cssom.sh" "$W" "$R" "$OUT/probes"
python3 -B "$G/replay-closed-cssom.py" --standards "$S" --corpus-root "$W" \
  --ledger "$S/goal-css81/release-css-progress.json" --specified "$OUT/probes/specified" \
  --computed "$OUT/probes/computed" --chromium "$CHROMIUM" --output "$OUT" \
  --pick "$G/exact-new-ids.txt"
```

Omit `--pick` to repeat the broad uncredited discovery. For the same-envelope
historical diagnostic, omit `--pick` and add `--retain-within --native-only`.
Run that against both exact CLI builds in separate output directories, then
use `seal-retention.py` to assert equality. The CSS Positioned Layout
specification covers [insets](https://www.w3.org/TR/css-position-3/#insets);
the [CSSOM resolved-value rule](https://www.w3.org/TR/cssom-1/#resolved-values)
distinguishes static computed serialization from box-derived used values.
