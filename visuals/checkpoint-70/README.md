# Native caption paint and unchanged website replays

The same ten top-level-only archives are still **0/10**. These separate linked
replays use their unchanged HTML and separately pinned CSS.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ now gets past
  `caption-side` with its two pinned stylesheets. It stops at the authored
  `th { text-align: inherit; text-align: -webkit-match-parent }` rule
  (normalized rule 47, byte 7979, original stylesheet byte 8328). Still no frame.
- https://tailwindcss.com/docs/installation/using-vite now evaluates the
  `hanging-punctuation` fallback on the explicit stock reference profile.
  A pinned Chromium experimental-flag control reverses the answer, so the
  signal is not treated as a generic property absence. The separate exact CSS
  diagnostic identifies the next blocker as the combined prefixed and
  unprefixed `backdrop-filter` feature query. Still no frame.
- https://vercel.com/ still reaches the active container rule under the
  explicit capture profile. https://threejs.org/examples/webgl_geometry_cube.html
  retains the separately enriched [scripts-disabled black viewport](../checkpoint-66/README.md),
  not a WebGL scene.

## Actual caption test frames (not site screenshots)

Eleven independent authored 180×100 RGB captures match at every pixel.
Five unsupported-caption controls refuse without output. These are not
original WPT passes.

| Same fixture | Zig | Pinned Chromium |
| --- | --- | --- |
| Default top caption | ![Zig top caption](table/top_initial-zig.png) | ![Chromium top caption](table/top_initial-chrome.png) |
| Inherited bottom caption | ![Zig bottom caption](table/inherited_bottom-zig.png) | ![Chromium bottom caption](table/inherited_bottom-chrome.png) |
| Caption-driven minimum width | ![Zig wide caption](table/caption_min_width-zig.png) | ![Chromium wide caption](table/caption_min_width-chrome.png) |

[Ten exact archived URLs](all-ten-top-level.json) ·
[Enriched results](enriched-standards.json) ·
[Linked capture boundaries](budget-and-sites.json) ·
[Exact Dashboard rule](dashboard-next-rule.json) ·
[Stock vs enabled runtime evidence](tailwind-runtime-capability.json) ·
[Caption comparison proof](table/compare.json).
