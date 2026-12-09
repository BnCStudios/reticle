# Checkpoint 53: genuine XHTML, used block heights, and CSS values

**CSS: 1,114 / 40,514 pinned WPT variants (2.7497%)**, up 443 from 671.
That is 407 newly supported variants and 36 newly verified variants
that already passed on the prior engine. The interim **5%** target is
2,026 variants, with 912 yet to verify. Counts are unique original
variants, not individual assertions, synthetic controls, or admitted pages.

- **299 XHTML reftests** now match pinned Chromium. The native
  `snapshot --certify-static --standards-body-flow --static-xhtml` route
  parses a bounded XML subtree as XHTML, not as recovered HTML. It keeps
  exact case-sensitive CSS names, literal closing structure, predefined
  and numeric entities, and CDATA. No scripts, unknown namespaces,
  external declarations, or resource loads are allowed in this profile.
  An early report verified 62 CSS2 passes. The full final run checked all
  2,710 eligible original CSS2 XHTML pairs: 285 matched pinned Chromium,
  including every earlier pass. Fourteen other XHTML passes were
  compared afresh, on the same exact native binary. This evidence update
  adds 223 passes without changing any production source.
- **104 CSSOM fixtures** now pass: 98 specified-value and six computed-
  value fixtures, including sizing, logical box properties, backgrounds,
  positions, transforms, shadows, decoration, and font values. This
  tests actual CSSOM behavior, not layout or paint for those families.
  All 438 earlier credited CSSOM variants in the replay cohorts held.
- **Four official variants** gained from true block-height constraints and
  six physical CSS units. The original physical-units fixture's seven
  assertions are one variant; no surrounding HTML was rewritten.
- A full preflight of **4,716** eligible original static HTML pairs
  produced 73 uncredited pairs for fresh comparison and 39 passes, of
  which 36 were already working and three overlap the new height lane.
  No failed, unsupported, or inconclusive pairs were credited.

## Verification and limits

Pinned WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32` and official
Chrome for Testing Headless Shell 158.0.8127.107. The merged native CLI
retained **212/212** earlier renderer witnesses. **26/26 authored full
frames** matched Chromium exactly, separate from the score. ReleaseSafe
cascade (125), layout (26), XHTML parser (4), and intake (107) tests
passed, plus ten intake and two XHTML CLI tests and a freestanding AArch64
layout build. No new production dependency.

JavaScript is unchanged at **5,384 / 53,832 (10.0015%)** on its separate
standalone Test262 ledger. This checkpoint does not rerun that full suite
or assert new HTML parser or browser Web API compliance.

[CSS score ledger](../zig-browser-compliance-v5/standards/goal-css53/release-css-progress.json)
links evidence by hash. Large replay reports use gzip-compressed JSON.
[Road to 5%](../zig-browser-compliance-v5/standards/goal-css53/NEXT_CSS_MILESTONE.md)
records which common prerequisites still keep original tests from rendering.
