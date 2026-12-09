# Same ten URLs, next replay

The identical top-level-only archive is still **0/10**. These replays use the
unchanged top-level HTML, not edited copies. In the separate enriched profiles
below, the exact linked stylesheet URLs are served from independently pinned
public captures; the original archive did not include these CSS bytes.

- https://react.dev/ now gets past the false sheet-wide cursor rejection.
  `@supports` checks inspect actual operands rather than comments, quoted text,
  or unrelated declarations. The original stylesheet's next blocker is active
  `@font-face` at raw byte 22620. No frame.
- https://tailwindcss.com/docs/installation/using-vite now gets past
  `@layer` handling and stops at a real unresolved leading `@supports`
  condition. Chromium evaluates that condition as false. Zig does not assume
  false from missing support. No frame.
- https://getbootstrap.com/docs/5.3/examples/dashboard/ still reaches the
  table rule with the held CSS. https://vercel.com/ still reaches the
  aggregate stylesheet limit. Neither produced a frame.
- https://threejs.org/examples/webgl_geometry_cube.html retains its real
  enriched scripts-off 1280×800 static frame. All RGB pixels are identical
  to pinned Chromium. This is the black viewport before WebGL, not the demo.

| Zig | Pinned Chromium |
| --- | --- |
| ![Zig frame](Three-scripts-off-Zig.png) | ![Chromium frame](Three-scripts-off-Chromium.png) |

[Top-level-only records for all ten](all-ten-top-level.json) ·
[Enriched three-site replay](enriched-standards.json) ·
[Exact linked replay for react.dev and vercel.com](react-vercel-enriched.json) ·
[Layer paint witnesses](layer-paint-controls.json) ·
[Leading feature condition](tailwind-leading-condition.json) ·
[Pixel comparison](three-static-pixel-proof.json).

## Top-level-only baseline

| Exact captured final URL | First refusal |
| --- | --- |
| https://www.mozilla.org/en-US/ | `InvalidStylesheetReference` |
| https://react.dev/ | `UnexpectedStatus` |
| https://developer.mozilla.org/en-US/ | `UncertifiedStylesheet` |
| https://github.com/ | `UnsupportedStylesheetPolicy` |
| https://tailwindcss.com/docs/installation/using-vite | `UnexpectedStatus` |
| https://getbootstrap.com/docs/5.3/examples/dashboard/ | `UnexpectedStatus` |
| https://threejs.org/examples/webgl_geometry_cube.html | `UnexpectedStatus` |
| https://www.openstreetmap.org/#map=11/37.7600/-122.4400 | `UncertifiedStylesheet` |
| https://web.dev/blog | `InvalidStylesheetReference` |
| https://vercel.com/ | `UnexpectedStatus` |
