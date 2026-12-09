# CSS checkpoint 14: bounded custom properties and var()

The [CSS Variables draft](https://drafts.csswg.org/css-variables/) distinguishes cascading specified items, substitution into the computed value, inheritance of that computed value, and invalidness/cycles. This change implements those mechanisms for the CSS properties already represented by the compositor; it is not a token stream engine or a full CSS Variables conformance claim.

- Custom-property names are ASCII, case-sensitive dashed identifiers. Winners honor selector specificity, author order, inline style and !important.
- A descendant inherits a parent's already substituted value. It cannot retroactively change that value by shadowing the parent's seed. The legacy source fragment path now supplies implied HTML/body style ancestry, without changing authored action IDs or compositor insets.
- A bounded whole-value `var()` expression can name a custom property or use a nested fallback. An unused fallback is validated for grammar, not evaluated. A genuinely followed cycle invalidates its members; a dependent can use its own fallback. A computed-invalid winner does not revive a losing declaration.
- The parser recognizes declaration boundaries in nested fallback parentheses/brackets, validates both names and expression syntax, and shares that actual grammar with `@supports`.
- Deliberately excluded: token concatenation such as `var(--n)px`, general functions containing interpolated parts, escaped/custom non-ASCII names, complex shorthand substitutions, registered properties, and unbounded work. The native CSS layout/paint model still has its existing bounds.

## Verified engine evidence

`wide_css_variables_preflight_v14.json` re-runs the exact archived WPT test/reference files for `variable-supports-09.html` and `variable-supports-60.html`. Each is 0 differing pixels **within each engine**; both were 1,398 differing Zig pixels in checkpoint 13. This is not cross-engine screenshot equality.

The same artifact measures six authored semantic controls. Chromium computes green on each and the Zig output matches its separately authored green reference on each: unused fallback cycles, an active self-cycle with consumer fallback, substitution before inheritance, invalid computed value not reviving a prior losing declaration, case-sensitive names, and importance before substitution.

The complete fixed 157-case native re-run uses the existing sealed checkpoint 12 Chromium evidence. It records 3 paired passes (2 more than checkpoint 13), 154 unsupported, no mismatches or harness failures. The CSS cascade, intake, freestanding build, and 23 styled CLI/2 Zig native tests passed. Core CSS distribution remains incomplete.

A fresh full two-engine replay of those same 157 fixtures is in
`wide_css_report_v14.json`: all Chromium records (including available
raster hashes) matched checkpoint 13, as did all test identities and blob
hashes; the 3 paired passes and 154 unsupported matched the cached-reference
native replay exactly. The 24 geometry observations also reproduced
checkpoint 13 exactly (21 matches, 3 gaps).

The independent all-eligible CSS Variables category replay spans all CSS
shards and is maintained separately by the integrator. Its 128 exact
reference pairs show 0 → 50 Zig matches, 42 → 15 differing renders, and
86 → 63 unsupported, with Chromium matching all 128. The category overlaps
shard 0, so do not sum the counts.
