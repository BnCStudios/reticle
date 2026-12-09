# Date-input host proof and unchanged URL replays

The same ten top-level-only archives remain **0/10**. The separate linked
replays use unchanged archived HTML and separately pinned stylesheets.

https://getbootstrap.com/docs/5.3/examples/dashboard/ clears its grouped
date-input selectors. The original page has one text input, not an eligible
date/time host. The next selector is `::-webkit-inner-spin-button`
(normalized rule 67, byte 9315, original stylesheet byte 9691). All three
captured responses succeeded; no frame. Actual eligible or ambiguous hosts
still refuse. Six authored no-match comparisons are exact and 13 negative
controls refuse. Separate pinned Chromium controls match the UA subparts
on real date/time inputs so the case cannot be discarded globally.

https://tailwindcss.com/docs/installation/using-vite and https://vercel.com/
still reach container queries. https://threejs.org/examples/webgl_geometry_cube.html
retains the separate [scripts-disabled black viewport](../checkpoint-66/README.md),
not a WebGL scene.

[Ten exact archived URLs](all-ten-top-level.json) · [Enriched replay](enriched-standards.json) ·
[Native host proof](datetime-host-proof.json) · [Chromium host controls](chromium-host-controls.json).
