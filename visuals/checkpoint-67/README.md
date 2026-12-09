# Same ten URLs, two more linked CSS gates

The identical top-level-only archive is still **0/10**. These enriched runs
use exact, separately pinned stylesheet captures and unchanged archived HTML.
They do not test navigation to the live public sites.

| URL | What changed in the enriched replay | First remaining blocker |
| --- | --- | --- |
| https://github.com/ | Eight exact anonymous sheets admitted, 1,191,226 bytes | Existing eight-sheet cap; no request for the ninth |
| https://vercel.com/ | All three exact CSS responses admitted, 1,130,552 bytes; leading feature check and escaped delimiters cleared | Cascade layer capacity |
| https://tailwindcss.com/docs/installation/using-vite | Both exact CSS responses admitted; leading feature check and escaped delimiters cleared | `@media (forced-colors:active)`, raw CSS offset 289550 in the separately pinned diagnostic |
| https://threejs.org/examples/webgl_geometry_cube.html | Reproduced the same enriched scripts-off static frame | JavaScript/WebGL scene not demonstrated |

For each of the first three, there is no Zig frame. The retained black viewport
for the final row has identical Zig SVG output and pinned Chromium PNG to
[the earlier side-by-side](../checkpoint-66/README.md).

Larger intake is opt-in on an explicit certified capture with allowed routes.
It does not raise the normal aggregate limit, the per-stylesheet limit, or the
number of sheets. It does not admit any new fetch origins by itself. Two
proprietary property spellings are absent in the pinned Chromium registry; this
resolves compound CSS feature checks through ordinary boolean logic. It does
not turn unsupported or unknown standard declarations into false. The scanner
preserves escaped delimiters without admitting escaped selectors into the rest
of the engine.

[Ten original replay records](all-ten-top-level.json) ·
[Exact budget and site receipts](budget-and-escape.json) ·
[Three enriched paired replays](enriched-standards.json) ·
[Separate feature boundary replay](isolated-feature-boundary-replay.json) ·
[Pinned Chromium property observations](pinned-chromium-alias-proof.json) ·
[Retained static frame hashes](three-static-retention.json).
