# Checkpoint 65: replay further real site-loading gates

[See the next ten-site replay and actual first-frame images](../visuals/checkpoint-65/README.md).
The same ten top-level-only archives still do not render. The separate,
explicitly resource-enriched scripts-off Three.js replay now emits a static
1280×800 frame matching pinned Chromium exactly. This is the expected black
frame, not the interactive WebGL scene.

| Pinned suite | Verified | Change |
| --- | ---: | ---: |
| CSS WPT original variants | 2,464 / 40,514 (6.08%) | +5 |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) | Unchanged |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) | Unchanged |

All 2,459 previously verified CSS variants held. The five new tests are
unchanged originals for measured ASCII CSS case transformation. Unchanged
site replays, screenshots, authored witnesses, and incorrect references do not
count toward spec coverage. [CSS ledger](../zig-browser-compliance-v5/standards/goal-css65/release-css-progress.json).

This cut adds scoped ASCII text transformation, cursor projection solely on
verified pointer-absent first frames, proof of absence for a few form control
types, actual bounded inert visible fallback layout, and explicit hash-bound
anonymous CSS sourced through loopback only. It does not fetch external URLs
directly, silently promote data-href, disable containment, or implement
general input, CORS, SVG or WebGL. Renderer SHA-256
`3387791498ebe0fba8c2861eda4711c5c97c6780a348a3c01c3df381d384993e`.
