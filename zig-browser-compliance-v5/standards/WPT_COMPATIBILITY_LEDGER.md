# Pinned WPT HTML/CSS/DOM Compatibility & Unsupported-Feature Ledger

This report is generated deterministically from `wpt_compat_ledger.json` and verified
against `visual-v34/full-suite-census.json`. Evidence classes are strictly separated:
**parser subset**, **offline fixtures**, **real browser evidence**, and **standards compliance**
are never pooled into a combined score.

- **Pinned WPT revision:** `87fa1c988337be8a0629c8f78d7a89c8d29d8c32` (manifest v9, SHA-256 `23694d9aff09428c...`)
- **Pinned Test262 revision:** `169bb1606b2fa39589677883e833eb5ebf210cd9`
- **Standards compliance claimed:** `false`
- **Hidden fallback to reference browser:** `false` (all lanes)

## Compatibility Accounting by Evidence Class

| Lane | Evidence Class | Unit | Exercised | Passed | Mismatches | Inconclusive | Unsupported | Skipped | Not Run | Denominator | Pass % of Full |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `wpt_css_sealed_default` | `real_browser_evidence` | `wpt_manifest_variant` | 4,716 | 136 | 63 | 3 | 4,514 | 0 | 35,798 | 40,514 | 0.34% |
| `wpt_html` | `real_browser_evidence` | `wpt_manifest_variant` | 0 | 0 | 0 | 0 | 0 | 358 | 11,095 | 11,453 | 0.00% |
| `wpt_dom` | `real_browser_evidence` | `wpt_manifest_variant` | 0 | 0 | 0 | 0 | 0 | 0 | 871 | 871 | 0.00% |
| `html_parser_dat` | `parser_subset` | `html5lib_dat_record` | 1,109 | 1,105 | 4 | 0 | 0 | 864 | 0 | 1,973 | 56.01% |
| `test262_standalone` | `real_browser_evidence` | `test262_source_file` | 399 | 399 | 0 | 0 | 0 | 0 | 53,433 | 53,832 | 0.74% |
| `conformance_v3_authored` | `offline_fixture` | `authored_fixture` | 13 | 7 | 0 | 0 | 6 | 0 | 0 | 13 | 53.85% |
| `real_site_offline_first_frame` | `real_browser_evidence` | `archived_site_first_frame` | 10 | 1 | 9 | 0 | 0 | 0 | 0 | 10 | 10.00% |

## Non-Poolable Overlaps

- **`wpt_html` vs `html_parser_dat`:** WPT html/ counts manifest test variants (11,453) across testharness/reftest/crashtest/manual/print-reftest; html5lib .dat records (1,973 across 62 files) are a parser-only unit and cannot be added to or substituted for WPT html/.
- **`test262_standalone` vs `wpt_vendored_test262`:** The WPT manifest includes 53,891 vendored Test262 variants alongside 80,434 non-Test262 variants (134,325 total). Vendored Test262 overlaps the separately pinned standalone Test262 suite (53,832) and cannot be double-counted.
- **`wpt_css_sealed_default` vs `conformance_v3_authored`:** Authored offline fixtures verify declared project contracts and known gaps, never WPT or rendered browser compliance.

## Documented Unsupported, Skipped, and Not-Run Features

| Feature ID | Lane | Evidence Class | Status | Affected | Reason |
|---|---|---|---|---:|---|
| `css_sealed_reftest_unsupported_features` | `wpt_css_sealed_default` | `real_browser_evidence` | `unsupported` | 4,514 | 4,514 of 4,716 sealed default-mode CSS reftests hit explicit engine-unsupported CSS properties, selectors, or layout features and fail closed without routing to Chromium; 35,798 additional CSS variants (including 8,412 testharness, 2,710 visual, 1,269 crashtest, 1,150 manual, 420 print-reftest, and un-enrolled reftests) remain not_run outside the sealed default runner. |
| `wpt_html_testharness_and_browser_apis` | `wpt_html` | `real_browser_evidence` | `not_run` | 11,095 | Full WPT html/ requires live testharness.js execution, browsing contexts, navigation, forms, media, canvas, and Web APIs not yet wired into an automated native WPT harness; 358 manual tests are skipped as non-automatable. |
| `wpt_html_manual_tests` | `wpt_html` | `real_browser_evidence` | `skipped` | 358 | Manual WPT tests require interactive human inspection and are excluded from automated headless execution. |
| `wpt_dom_testharness_and_events` | `wpt_dom` | `real_browser_evidence` | `not_run` | 871 | No automated WPT dom/ testharness runner is yet connected to the native JS+DOM host; all 871 pinned WPT dom/ variants are explicitly tracked as not_run with zero hidden fallback. |
| `html_parser_dat_excluded_subclasses` | `html_parser_dat` | `parser_subset` | `skipped` | 864 | Excluded from the sealed primary document-tree projection lane to maintain strict inert-markup isolation; fragment and raw-text projections are tracked separately without double-counting. |
| `test262_outside_sealed_profile` | `test262_standalone` | `real_browser_evidence` | `not_run` | 53,433 | Outside the sealed 399-file baseline adapter; supplemental same-pin Test262 expansions are tracked separately without altering the fixed 53,832 denominator. |
| `conformance_v3_documented_gaps` | `conformance_v3_authored` | `offline_fixture` | `unsupported` | 6 | Six pinned divergences in zig-browser-conformance-v3/fixtures.json fail closed and are regression-checked rather than silently skipped. |
