# Bounded native button paint and unchanged URL replays

The same ten top-level-only archives remain **0/10**. Linked resource
replays use unchanged archived HTML and separately pinned CSS.

https://getbootstrap.com/docs/5.3/examples/dashboard/ now clears
`-webkit-appearance:button` and stops at `::-moz-focus-inner` (normalized
rule 60, byte 8784, original stylesheet byte 9133). All three captured
responses succeed. The exact page still has no Zig frame.

https://tailwindcss.com/docs/installation/using-vite and https://vercel.com/
still reach actual container queries. https://threejs.org/examples/webgl_geometry_cube.html
retains the prior enriched [scripts-disabled black comparison](../checkpoint-66/README.md),
not its WebGL scene.

## Authored controls (not site screenshots)

Eight independent native controls matched every RGB pixel in pinned Chromium.
The engine preserved the actual clickable bounds of enabled controls and
did not expose a click action for disabled controls. Ten unproved or
unsupported cases refused without output.

| Same fixture | Zig | Chromium |
| --- | --- | --- |
| Author-painted button | ![Zig button](button/prefixed_solid.png) | ![Chromium button](button/prefixed_solid-chromium.png) |
| Disabled control | ![Zig disabled button](button/disabled_control.png) | ![Chromium disabled button](button/disabled_control-chromium.png) |

[Ten exact URLs](all-ten-top-level.json) · [Enriched replays](enriched-standards.json) ·
[Linked capture checks](budget-and-sites.json) · [Native paint/action controls](button/proof.json) ·
[Browser reference diagnostic](dashboard-chromium-appearance.json).
