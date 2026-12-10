# Checkpoint 85: native HTTP byte input, multiple containers, and wider built-ins

Baseline is exact private checkpoint 84, `80b54c73b916c2dedfa0f63130bbce6a82b20b59`. The production paths remain pure Zig. The same pinned inventories and Chromium Headless Shell 158.0.8127.107 reference are used.

| Scope | Verified / full pinned inventory | Inventory coverage | Change |
|---|---:|---:|---|
| Test262 standalone originals | 8,020 / 53,832 | 14.90% | +247 exact originals, both modes |
| CSS WPT variants | 2,576 / 40,514 | 6.36% | +35 typed CSSOM original variants |
| HTML tree-construction records | 1,950 / 1,973 | 98.83% | Unchanged |

These are cumulative verified counts against the pinned inventories, not complete browser-wide compliance. The separate input, authored layout, and archive tests below do not increment the HTML tree or CSS rendering ledgers.

- [JavaScript native methods](../zig-browser-compliance-v5/standards/goal-js85/README.md): first-class Object, Array, Number, String, JSON, and global built-ins, plus nine true generic Array mutations. 494 of 494 new required modes agree with Chromium; 15,411 old raw-mode observations unchanged.
- [CSSOM](../zig-browser-compliance-v5/standards/goal-css85/CSSOM_V85.md): 35 exact upstream variants and 1,142 original assertions for gap-decoration, corner/border-shape, and zoom behavior. These are serialization/computed-style gains, not a claim of painted gap styles.
- [HTTP document bytes](../zig-browser-compliance-v5/standards/http-byte-input-v85/README.md): the pure Zig decoder now powers a real opt-in production certified HTTP snapshot. Exact transport label/BOM/meta handling and narrowly recognized linked UTF-8 CSS preambles preserve original-byte integrity. Eight full RGB authored HTTP renders match Chromium; 19 legacy capsules are byte-identical and 19 refusal controls pass. Eleven original byte-stream pages decode correctly and pass linked CSS admission; all eleven remain unsupported for native text, with no render credit.
- [Multiple CSS container hosts](../zig-browser-compliance-v5/standards/move37-hosts-v85/README.md): actual nearest-host selection, sibling isolation, guarded nested geometry, and no fallback to a farther true host when the nearer query is false. Fourteen new authored frames are pixel-exact, eleven also match action geometry. The separately [measured 20 original script-free WPT pairs](../zig-browser-compliance-v5/standards/move37-wpt-frontier-v85/README.md) still do not get native credit.

## Exact archived pages

The [archived site gate](../zig-browser-compliance-v5/standards/site-gate-v85/README.md) used final native renderer SHA-256 `ab4e60b457d34d7de0f0e15c02a9911ac9a1baf09e17ae523f366edcefcb91d1`.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ moved from rule **589 → 1033** at 1280 px and **382 → 691** at 390 px, with zero native frames. The actual desktop blocker is sticky positioning and the narrow branch still stops at the hidden fixed offcanvas panel. [Authored CSS rendering controls](../zig-browser-compliance-v5/standards/dashboard-native-v85/README.md) verify the new scoped paint and selector behaviors rather than crediting a compile position as an image.
- Same ten original top-level results, no new native content frames. Restored https://threejs.org/examples/webgl_geometry_cube.html still matches the historical opaque black scripts-off background only, not WebGL.

See the [integrated verification receipt](verification-v85.json) for exact final hashes and retention counts.
