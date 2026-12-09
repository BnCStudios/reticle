# Exact WPT CSS values census and cross-profile scorecard

Pin: WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. The vendor SourceFile manifest identifies 40,514 CSS test variants in 58,834 tracked CSS files. The target is 608 distinct variants. Support files are not in that numerator. Only actual nonuniform test/reference raster relationships are eligible for credit in this lane, which is intentionally narrower than the full denominator.

The value-focused standalone reftest cohort is isolated from the css-color, flex and selector work. It verifies raw Git bytes for both sides. The broadened checker allows inert CSS comments in a token-aware scanner, but never changes input files or admits CSS escapes, URLs, linked resources, active markup, custom headers, multiple references, or non-leaf references. Tentative filenames may qualify when their original manifest variant is independently static under exactly the same rules. Chromium receives the original bytes over loopback with CSP denying scripts, external resources, navigation and form actions.

Recreate the cohort and replay with actual exact renderer binaries:

```sh
D=zig-browser-compliance-v5/standards/goal-css45
S=$(echo wpt-css-corpus-v12/wpt-*)
G=chromium-reference-local/wpt-official-v7/source
I=wide-conformance-v16/css-inventory-v15.json

python -B "$D/values-reftests.py" --source "$S" --git-tree "$G" --inventory "$I" \
  --inventory-only --output "$D/values-cohort-inventory.json"

python -B "$D/values-reftests.py" --source "$S" --git-tree "$G" --inventory "$I" \
  --sealed-cohort "$D/values-cohort-inventory.json" \
  --chromium "$CHROME" --native "$BROWSER" --rasterizer /usr/bin/inkscape \
  --baseline wide-conformance-v40/default-css.json --native-first --jobs 4 \
  --output "$D/values-release-results.json"

python -B "$D/values-verify.py" --source "$S" --git-tree "$G" --inventory "$I" \
  --native "$BROWSER" --historical wide-conformance-v40/default-css.json \
  --historical wide-conformance-v40/visual/flex-wpt-release.json \
  --lane "$D/values-release-results.json" --output "$D/values-release-ledger.json"
```

Native-first still takes fresh Chromium screenshots for every creditable candidate; Chromium is explicitly not attempted for a native nonpass. Removing that switch attempts Chromium even for supported-manifest cases Zig cannot render. Historical 136 default and 2 named flex pass IDs are carry-forward context only. The final gate accepts only reports of the same binary SHA passed with --native, validates original file identities and the exact relation, stores native rendering profiles per URL, and never sums overlaps. Use --gate to require 608 final-binary-verified distinct URLs. This metric is neither Chromium pixel equality nor overall CSS conformance.

The optional recovered HTML engine path is a third explicitly named profile:
add `--recovered-profile` only for a binary carrying the fail-closed static
HTML recovery patch. It uses all of `--certify-static`,
`--standards-body-flow`, and `--recover-static-html`.
`--persistent-reference` with `--native-first` uses one pinned Chromium
process but a fresh JavaScript-disabled context per exact pair, preserving
the original document bytes and independent raster evaluation.
