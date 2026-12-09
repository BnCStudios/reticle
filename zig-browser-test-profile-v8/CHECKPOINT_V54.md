# Checkpoint 54: explicit Grid and real font runs

**1,264 / 40,514 CSS variants (3.12%), +150; 762 to the 5% milestone.**

New distinct CSSOM 46; static exact MIME 44; recovered HTML 1; Ahem-linked 53; explicit Grid 6.

Frozen native retention cohorts: 212 prior CSS render relations, 299 XHTML relations, 36 additional historical pairs, and 542 CSSOM cases. Separately, the current ReleaseSafe modules passed 109 intake, 37 layout and 5 XML unit tests.

Production remains pure Zig. This is a bounded static browser milestone, not a new claim about live site or full specification compatibility.

- CSS Grid now runs through the browser's cascade, used layout, paint, and action geometry, rather than a standalone math probe. Fixed and definite percentage tracks, bounded `minmax(fixed, fr)`, gaps, sparse placement and spans work in the certified profile. The same Zig CLI produced three exact RGB frames against Chromium and a button's actionable rectangle matched its painted box at each viewport; its ID survived resizing. Do not infer general Grid, intrinsic sizing, implicit tracks, absolute grid containing blocks, baseline alignment, overlapping items, or subgrid.
- The font path loads the pinned WPT Ahem stylesheet and TTF through explicit host-supplied assets, with no network access or replacement glyphs. Mixed regular and bold inline runs use actual registered faces with equal strut metrics and supported ASCII only; unsupported face, mixed font sizes and baseline requirements remain refusals. Preserve spaces and explicit line breaks on fitting `white-space:pre` / `pre-wrap` runs, not arbitrary wrapping or hanging spaces. Exact controls exercise X, p, É, the transparent space, a blank line and final line break. A single direct anonymous body text run is admitted without merging arbitrary inline siblings.
- Exact XHTML support adds the scalar NBSP for approved W3C stock document types, with no external DTD or entity expansion. Keep HTML recovery, exact document MIME, accessibility/action claims, and score scopes separate.
- The specified/computed CSSOM probes cover additional bounded radius, border-image, color scheme, font-size-adjust, and keyword values. They are independent of actual layout and paint; context-dependent metrics still require the actual selected font. Replays bind the original WPT sources, complete expected assertions, and pinned Chromium.

## Score provenance

The denominator is 40,514 original CSS variants at pinned WPT revision `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; the Chromium oracle is the normal-sandbox Chrome for Testing Headless Shell `158.0.8127.107`. Authored controls, blocked, ignored, unrun, Chromium divergences, and incomplete tests add nothing. Ahem proofs distinguish exact stylesheet response from an actual requested font; absence of a font request is only credited on a stylesheet-only original case when the Zig frame likewise did not use Ahem. Test and reference must both be original bytes and satisfy their unmodified relationship in both engines.

The full earlier [v53 ledger](../zig-browser-compliance-v5/standards/goal-css53/release-css-progress.json) remains the carry-in. The checkpoint's [scorecard](../zig-browser-compliance-v5/standards/goal-css54/release-css-progress.json) records distinct variant IDs, final native hashes, exact replay cohorts, and local witness file hashes. No earlier HTML tree or JS language result is increased by this CSS work; general web API parity is unmeasured.
