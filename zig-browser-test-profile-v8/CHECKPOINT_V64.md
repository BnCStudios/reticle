# Checkpoint 64: iterative ten-site loading fixes

[See the ten-site blocker matrix and replay evidence](../visuals/checkpoint-64/README.md).
The unchanged archive still produces zero usable Zig frames; this cut advances
real first blockers on four document-scope sites and on the bounded Bootstrap,
Mozilla, Tailwind, and Three.js resource profiles.

| Pinned suite | Verified | Change |
| --- | ---: | ---: |
| CSS WPT original variants | 2,459 / 40,514 (6.07%) | +31 |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) | Unchanged |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) | Unchanged |

Every previously verified CSS variant survives the exact release build. The 31
additions are actual vertical-align render results against unchanged original
WPT and pinned Chromium. No case is credited for a rejection, a partially
admitted site, or an authored control. [CSS release ledger](../zig-browser-compliance-v5/standards/goal-css64/release-css-progress.json).

The runtime contains only Zig production changes. Fixed-first-frame projection
of literal overscroll boundary policies is limited to a static viewport with
no scroll input; it does not implement interactive overscroll. The linked
stylesheet transport remains loopback-only with explicit authorized capture
identity and count, byte, and compiled cascade bounds.

Renderer SHA-256
`29ebb917d95cb63c1b3cacac8dc394c1e4733d1a95e572f338598b82ccf45495`;
pinned Chromium Headless Shell `158.0.8127.107`.
CSS release-safe: 159 cascade, 140 intake, 58 layout tests.
