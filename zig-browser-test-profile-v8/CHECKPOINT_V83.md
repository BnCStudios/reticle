# Checkpoint 83: larger Chromium parity batch

Baseline: Git checkpoint 82 at `4ebc55e63a6e1fabc5fead52e5ffb0ee226fac95`. Production is still pure Zig. The same pinned CSS WPT and Test262 inventories are used, with Chromium Headless Shell 158.0.8127.107 as reference.

| Pinned scope | Verified / full inventory | Inventory coverage | Change |
|---|---:|---:|---|
| CSS WPT variants | 2,524 / 40,514 | 6.23% | +24 originals; 17 native CSSOM implementation gains and 7 newly measured |
| JavaScript Test262 standalone originals | 7,360 / 53,832 | 13.67% | +229 originals across 27 String method families |
| HTML tree-construction records | 1,950 / 1,973 | 98.83% | Unchanged; separate serialization and contextual fragment coverage below |

These are verified counts against frozen inventories, not browser-wide compliance or a rescore of all historical eligible profiles. Each new original CSS variant must pass all assertions in both engines, and each new Test262 original must pass both required modes. None of the authored native visual controls adds official test credit.

## Standards and renderer

- [CSSOM](../zig-browser-compliance-v5/standards/goal-css83/CSSOM_V83.md): improved computed flex, logical size, counters, numeric/time values, borders and Grid placement and added strictly bounded support for original static matrix assertions. 676 original helper assertions across the 24 new variants. CSSOM is independent of paint support.
- [ECMAScript](../zig-browser-compliance-v5/standards/goal-js83/README.md): first-class String prototype methods with real descriptor identity, receiver-brand rules, and observable coercion order. Pinned Chromium and Zig agree on 458 fresh required modes; 14,127 raw prior mode comparisons are byte-identical. Historical context is still required for 439 prior raw modes.
- [HTML](../zig-browser-compliance-v5/standards/goal-html83/README.md): 374 serialization subtests in eight admitted original files; 68 of those also match via native parsing and serialization of the full original HTML. Ten separate contextual fragment tokenizer cases also pass end to end. 10,277 previous CLI results unchanged; six old tree records requiring active script interleaving are not credited.
- [Move 37](../zig-browser-compliance-v5/standards/move37-container-v83/README.md): direct native first-frame fractional container queries, with exact CSS content-box measurements, layered cascade, and matching paint and interaction bounds in all 13 authored cases. Nested named/multi-host and mutable production behavior remain out of scope; the adjacent [nested gap report](../zig-browser-compliance-v5/standards/move37-nested-frontier-v83/README.md) gives measured boundaries.
- [Expanded replay](../zig-browser-compliance-v5/standards/capture-replay-v83/README.md): explicitly expanded manifests raise the 8 occurrence/identity cap to 32 without increasing unrelated byte or compiled-rule budgets. Two authored permutations of 24 links (23 unique routes) paint differently as expected, and their full RGB agrees with Chromium. Error output preserves the first diagnosis under regular-file redirection and keeps failed snapshots atomic.

## Unchanged archived sites

[The real page gates](../zig-browser-compliance-v5/standards/site-gate-v83/README.md) used final renderer SHA-256 `071567e3fe4d37144dd92569393012196a2c66319494a2fe3692bbeff3cff7f1`.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ advanced across [11 verified replay steps](../zig-browser-compliance-v5/standards/dashboard-paint-v83/README.md), from rule 339 to rule 509, with exact same three routes. Full inset color and table alignment, first-frame transition scope, opaque color blending, variable padding, and specific selector-owner rules agree on 17 paired authored frames; unsupported routes pass 15 negative controls. Dashboard itself still refuses the button-state selector group and emits no frame. Chromium shows the first-child active branch is reachable during mouse-down, so initial-only proof cannot be used for interactive revisions.
- The ten unmodified top-level-only captures retain the same ten stylesheet refusals. Restoring the exact historical official stylesheet for https://threejs.org/examples/webgl_geometry_cube.html separately reproduces the prior exact black Chromium and Zig frame with scripts off. That is a background, not WebGL or a new visible success.
- [Integrated verification receipt](verification-v83.json): 197 native CSS intake tests, 39 loopback tests, two diagnostic tests, two XHTML tests, all 14 prior authored production container frames, and 2,067 exact pinned opt-out inputs unchanged (1,852 rendered and 215 refused). Rebuilt final-source CSSOM adapters reproduce all 24 newly scored original variants.
