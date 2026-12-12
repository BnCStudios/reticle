# Authored compatibility and unchanged frozen archive

Use the pinned Chromium Headless Shell 158.0.8127.107 and the native
ReleaseSafe executable from this revision. These gates check distinct
profiles, not a universal conformance claim.

- `trace-owned-parent-journey`: original schema-2 authored documents and
  unchanged script; 7 observable frame states per story. Native external
  uses the explicitly pinned classic-script option; default remains inert.
  Record exact requests per visit, while allowing Chrome's concurrent CSS
  and script fetches to reach the server in either sibling order.
- `stock_font_query.py --renderer NATIVE --chromium CHROME --output REPORT`:
  126 authored linked `@supports` comparisons with each inverse query.
  Render the same two rectangles, then compare full RGB. Stock-profile
  feature-query behavior is different from declaration eligibility.
- `zig-browser-style/tools/stock_tracking_regression.py`: the real font
  backend verifies optional ligature suppression and the absence of
  the requested feature tags in one exact monospaced stock fallback.
  Width results alone do not assert layout, paint or a page render.
- `zig-browser-html-oracle-v6/tests/chromium_text_policy.py`: explicit inert
  diagnostics only; separate Chrome behavior from default WPT credit.
- `receipt.json` binds the scripts-off archive replay, visual receipt and
  separately pinned font refusal. Baseline and candidate keep the same
  ten original rows and all 2,067 retained results. Bootstrap still has
  45,561 different pixels out of 1,024,000; it is the only nonblank frame.

Validate the checked-in archive receipts (does not run either engine):

```sh
evidence=zig-browser-compliance-v5/standards/native-owned-classic-wave368
python3 -B zig-browser-release-gates/archive_trace.py \
  --revision "$(git rev-parse HEAD)" --release "$evidence/receipt.json" \
  --replay "$evidence/ten.json" --visual "$evidence/visual.json" \
  --font-supplement "$evidence/font-site.json"
```

Use the full commit from which you obtained these receipts, not an unrelated
build or a later replay. The checked-in report is the product comparison;
the complete 2,067-row retention replay is hashed but not duplicated here.
