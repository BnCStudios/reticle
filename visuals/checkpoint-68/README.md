# Same ten URLs, layer metadata and media queries

The unchanged, top-level-only archive is still **0/10**. The separate enriched
runs use the original archived documents plus individually pinned stylesheet
bodies. None of the URLs below gained a Zig frame.

- https://vercel.com/ still admits all three captured stylesheets. The first
  blocker was a 4,097th layered rule in the first stylesheet, not too many
  named layers. Packing the marks lets the stylesheet advance, without
  increasing the proof, compiled rule, or memory limits. The combined build
  reaches another unsupported media condition. A differential probe of its
  original query preludes isolated `@media not all and (pointer:coarse)` at raw
  asset byte 383043; this is a query-engine result, not a new frame.
- https://tailwindcss.com/docs/installation/using-vite gets past the
  `forced-colors` media feature for the unforced reference profile. It still
  reaches an unsupported media condition; the separately instrumented
  replay identifies `@media not all and (hover:hover)`.
- https://github.com/ still reaches the eight-linked-stylesheet limit. A
  separate audit found 23 links with real hrefs and 20 distinct URLs.
  Reusing verified response bytes would not remove the repeated rules from
  cascade order.

https://threejs.org/examples/webgl_geometry_cube.html still reproduces the
scripts-off SVG and Chromium PNG from the [prior enriched frame
comparison](../checkpoint-66/README.md), black before WebGL runs.

[Ten original outcomes](all-ten-top-level.json) ·
[Linked-resource replays](budget-and-layer.json) ·
[Enriched comparison](enriched-standards.json) ·
[Original forced-colors partial evidence](forced-colors-partial-wpt.json) ·
[Identical static frame hashes](three-static-retention.json).
