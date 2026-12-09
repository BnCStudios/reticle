# Real table paint controls and next URL blockers

The original ten top-level-only captures are still **0/10**. The separate
enriched runs use the exact archived HTML and separately pinned CSS bodies.

- https://tailwindcss.com/docs/installation/using-vite now clears the
  pointer and hover media queries. The next refusal is an unresolved
  capability check. The separate diagnostic build identifies the active
  `@supports not (hanging-punctuation:var(--tw))`.
- https://vercel.com/ clears the pointer queries with all three captured
  stylesheets on the expanded capture profile. Its next unsupported rule is
  `@container not (min-width:1200px)`, not a viewport media query.
- https://getbootstrap.com/docs/5.3/examples/dashboard/ still reaches
  `table{caption-side:bottom;border-collapse:collapse}` with its two pinned
  stylesheets. The new narrow table path does not cover that page's entire
  layout. It still has no frame.
- https://threejs.org/examples/webgl_geometry_cube.html still produces the
  same separate scripts-disabled black static frame shown in the
  [paired frame comparison](../checkpoint-66/README.md). It is not WebGL.

## New authored table controls (not site screenshots)

These are actual captures made from the same authored fixtures in Chromium
and Zig. Four 180×100 RGB pairs match at every pixel. The Ahem font deliberately
draws solid square glyphs to make spacing and wrapping unambiguous.

| Fixture | Zig | Pinned Chromium |
| --- | --- | --- |
| Unequal automatic tracks | ![Native unequal tracks](table/auto_tracks-zig.png) | ![Chromium unequal tracks](table/auto_tracks-chrome.png) |
| Word wrapping | ![Native wrapping](table/wrapping-zig.png) | ![Chromium wrapping](table/wrapping-chrome.png) |
| Empty cell | ![Native empty cell](table/empty_cell-zig.png) | ![Chromium empty cell](table/empty_cell-chrome.png) |
| Stronger collapsed row edge | ![Native collapsed edges](table/strong_edges-zig.png) | ![Chromium collapsed edges](table/strong_edges-chrome.png) |

[Ten exact URLs](all-ten-top-level.json) · [Linked CSS replay](budget-and-sites.json) ·
[Enriched result](enriched-standards.json) · [Exact next token diagnostics](archived-site-diagnostics.json) ·
[Pointer reference measurements](chromium-pointer.json) · [Table proof and six negative cases](table/compare-tight.json).
