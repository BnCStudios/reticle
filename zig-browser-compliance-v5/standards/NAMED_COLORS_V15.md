# Opaque CSS named colors

The production Zig cascade now resolves all **148 opaque named colors**
listed by [CSS Color Level 4](https://www.w3.org/TR/2026/CRD-css-color-4-20261207/#named-colors),
including aliases and ASCII case-insensitive spelling. A read-only static
map is searched with one bounded stack buffer; no runtime dependencies
were added. Contextual colors, system colors and transparency are not
represented by this opaque RGB table.

`named_color_reference_v15.py` reads numeric expected values from the
exact pin's [WPT CSSOM data](https://github.com/web-platform-tests/wpt/blob/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/css/css-color/parsing/color-computed-named-color.html)
(147 opaque names after de-duplication) and adds the specified
`rebeccapurple`. It runs a locally authored CSSOM probe in the pinned
Chromium and compares a fresh native intake snapshot for each name and
uppercase spelling. It does not execute the upstream script harness.

**On the same 296 derived probes**, checkpoint 14 matched 32 and rejected
264, while the new Zig build and Chromium both match all 296. These are
not broader stylesheet or browser-wide compliance scores. Pure Zig
cascade and CSS intake ReleaseSafe audits and the existing styled runtime
checks passed.

The independent pinned CSS variables category also improved on the same
128 pairs: **50 → 73** match. The native replay against the frozen
Chromium report recorded 40 unsupported, 15 mismatching, and no lost
passes. Every one of the 23 recovered pairs was then freshly rerun in
both engines at the original pin, with unchanged Chromium proof. The
148-name probes and the 128-pair category are separate measures.
