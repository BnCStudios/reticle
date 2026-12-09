# Zig browser checkpoint 30

This private source checkpoint advances the existing pure Zig styled browser. It includes the previous checkpoint's adapters and verified content hashes. No new engine dependencies, public publication, credential capability or origin capability are introduced.

## Verified changes
- Inherited `color-scheme` chooses the appropriate pinned headless Chromium light/dark palette. `prefers-color-scheme` separately follows the environment. Root canvas defaults, six system colors, and the scoped button background/text paint are wired into the Zig-to-Burin snapshot. Fixed light/dark, nested resets and inherited styles, both preferences, explicit authored RGB and deferred variables have direct Chromium comparisons.
- The restricted certificate now admits mixed ordinary/custom declarations by validating and retaining their exact source order. The custom-only projection remains separate. Independent limits are 8 ordinary and 512 custom declarations for the opt-in compact mode; the legacy limit is unchanged. No unsupported ordinary declaration is dropped.
- The native gate matched 98 foreground/background pairs and four root canvas colors. The exact mixed gate matched 18 further pairs, including the verbatim Bootstrap dark theme rule with its single ordinary declaration and 52 custom declarations, and adversarial order and priority controls. Seven scope/cap controls deliberately refused atomically across these two gates. Foreground evidence compares emitted glyph fill with Chromium computed foreground. Background evidence samples Chromium interior pixels separately. This is not a claim about overall widget shape, glyph rasterization or full CSS.
- Real loopback replay of the frozen Dashboard retains both stylesheet paths and validates the primary stylesheet SRI. It now accepts the first two normalized rules and stops at rule 3, `*,::after,::before{box-sizing:border-box}`, with `UnsupportedSelector`. No native Dashboard screenshot was emitted. Do not skip the pseudo-element branches merely to produce a screenshot.

## Reproduce
Use Zig 0.17.1 and the pinned sandboxed Chrome for Testing Headless Shell 158.0.8127.107. From this profile:
```sh
zig build test-color-scheme test-mixed-css test-compact-css test-certified-css \
  -Dchromium=/absolute/path/chrome-headless-shell \
  -Dstyled-candidate=/absolute/path/zig-styled-browser \
  -Dbootstrap-css=/absolute/path/to/the-exact-frozen-bootstrap.min.css
```

See `zig-browser-compliance-v5/standards/color-scheme-v29/` for exact hashes, authored comparisons, Chromium-only navbar geometry, and frozen replay traces. The checked-in Chrome and WPT identifiers refer to external test inputs, not production dependencies. Full HTML, CSS and JavaScript conformance is not established.

## Next CSS gates

The exact Bootstrap comparator measured two visible generated `::after` border boxes (8×4 CSS px each, at both 767px and 1280px); no laid-out `::before` nodes. See the separate CDP border-quad report. Empty-string `content` generates a box; it is not `none`. Keep generated boxes in a separate presentation domain, not as synthetic agent actions or fake DOM nodes. Verify all of: selector-list and specificity rules, absent/dormant vs empty or visible generated content, flow contribution before/after real children, local foreground inheritance, transparent side borders, and the originating element's action/hit geometry. If generated content or its consequences are not provable, continue refusing the certified frame. Primary source: https://www.w3.org/TR/css-pseudo-4/#generated-content.

The broader WPT rerun newly exercises deprecated system-color alias fixtures now that their modern reference swatches parse; these are not new matches. Keep alias compatibility separate from modern palette paint and consult the normative mapping: https://www.w3.org/TR/css-color-4/#deprecated-system-colors. Do not reinterpret the alias as an arbitrary RGB or hide cases behind invalid `@supports`.
