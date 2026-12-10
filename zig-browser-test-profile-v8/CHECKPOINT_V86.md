# Checkpoint 86: native HTML text, sticky scrolling, and size containers

The pure-Zig engine was rebuilt from checkpoint 85 (`55ea46f5123c00e380f496524a4e954c86d5338c`) and compared with pinned Chromium Headless Shell 158.0.8127.107. Denominators are the complete pinned inventories for these scored scopes, not overall browser compliance.

| Scope | Verified / inventory | Coverage | Net change |
|---|---:|---:|---:|
| Test262 originals | 8,354 / 53,832 | 15.52% | +334 |
| CSS WPT variants | 2,592 / 40,514 | 6.40% | +16 |
| HTML tree construction | 1,950 / 1,973 | 98.83% | Unchanged |

- [JavaScript](../zig-browser-compliance-v5/standards/goal-js86/README.md): String wrapper UTF-16 indices and immutable descriptors; ordered Array property operations and length coercion; classic constructors, live prototypes and bounded Reflect.construct. All 668 new required modes agree; 15,905 prior raw mode observations stayed identical. Historical scoring wrappers were not rerun.
- [CSSOM](../zig-browser-compliance-v5/standards/goal-css86/CSSOM_V86.md): 15 exact original variants, 490 assertions, 45 authored comparisons. The pinned Chromium line-height split is documented and uncredited. These CSSOM gains do not imply paint parity.
- [Container sizing](../zig-browser-compliance-v5/standards/move37-size-v86/README.md): true eligible ancestor content-box measurements; six container-relative height units; 23 authored RGB matches and 11 atomic refusals. The unchanged `container-units-rule-cache.html` test and reference both match Chromium pixel for pixel. Still 19 refusals in the other exact cases. The [combined CSS ledger](../zig-browser-compliance-v5/standards/goal-css86/release-css-all-v86.json) de-duplicates CSSOM and reftest credit.
- [Sticky positioning](../zig-browser-compliance-v5/standards/sticky-position-v86/README.md): 60 full RGB snapshots cover viewport offsets, top/bottom containment, overlap, and hidden versus clip scrollports. 10 unsupported controls still fail atomically. This is static snapshot positioning, not live scrolling or sticky action support, and no WPT credit is taken.
- [HTML byte transport and entities](../zig-browser-compliance-v5/standards/html-char-refs-v86/README.md): 12,788 tokenizer observations and nine authored HTTP pages match. All 11 unchanged byte-stream WPT inputs now produce native frames with a pinned font; all 11 reproduce the existing 100 px box check. No HTML tree or full testharness credit claimed. The script-off profile does not perform arbitrary browser script execution.

## Archived real sites

The [final replay](../zig-browser-compliance-v5/standards/site-gate-v86/final-gates.json) saw zero nonblank content frames in the original ten top-level-only captures. The separate exact linked replay at https://getbootstrap.com/docs/5.3/examples/dashboard/ moves **1033 → 1045** at 1280 px, where the active visually-hidden utility needs true clipping and must preserve accessible text. Its 390 px run stays at **691**, with the fixed offcanvas panel still unsupported. Neither Dashboard run emitted a frame. https://threejs.org/examples/webgl_geometry_cube.html only reproduces the historical scripts-off black background, not scene contents.

The [integrated receipt](verification-v86.json) binds all release results to source and measured binary hashes. All 2,067 pinned default-profile input outputs/refusals were byte-identical. To rerun that gate from this test-profile directory:

```sh
zig build test-static-render-retention -Dwpt-source=/absolute/pinned-wpt \
  -Dstyled-baseline=/absolute/checkpoint-85-renderer \
  -Dstyled-candidate=/absolute/checkpoint-86-renderer -Dcss-jobs=6
```
