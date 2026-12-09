# Native table alignment and unchanged website replays

The same ten top-level-only archives remain **0/10**. These separate linked
replays use unchanged archived HTML and separately pinned stylesheet bodies.
No URL below produced a new Zig frame.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ clears
  `text-align: -webkit-match-parent` with both linked sheets. It now stops at
  `button:focus:not(:focus-visible){outline:0}` (normalized rule 51, byte
  8165, original CSS byte 8514).
- https://tailwindcss.com/docs/installation/using-vite gets past the
  `backdrop-filter` support query. Supported deferred syntax can be queried;
  actually applying an unimplemented backdrop filter still refuses the frame.
  The next exact unresolved condition is `@supports (grid:var(--tw))`
  (raw at-rule byte 430665 in the first captured sheet).
- https://vercel.com/ still reaches the active container rule under the
  explicit capture profile. https://threejs.org/examples/webgl_geometry_cube.html
  retains the separate [scripts-disabled black frame](../checkpoint-66/README.md),
  not a WebGL scene.

## Authored alignment captures (not site screenshots)

Twelve authored 180×100 RGB pairs match at every pixel; four unsupported
controls refuse without output. These are not original WPT passes.

| Same fixture | Zig | Pinned Chromium |
| --- | --- | --- |
| Default header centering | ![Zig header](table/th_default_centers-zig.png) | ![Chromium header](table/th_default_centers-chrome.png) |
| Match-parent alignment | ![Zig header](table/th_prefixed_uses_start-zig.png) | ![Chromium header](table/th_prefixed_uses_start-chrome.png) |

[Ten exact URL records](all-ten-top-level.json) ·
[Enriched results](enriched-standards.json) ·
[Captured resource receipts](budget-and-sites.json) ·
[Exact selector diagnostic](dashboard-next-selector.json) ·
[Next Tailwind condition trace](tailwind-next-query.json) ·
[Native table tests](table/compare.json).
