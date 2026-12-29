# reticle-svg

Standalone, bounded, pure-Zig 0.17.1 SVG parser and anti-aliased software rasterizer (`RGBA8888`).

## Modules
- `src/xml.zig`: Bounded XML parser supporting elements, attributes, entities, comments, processing instructions, CDATA, and strict node/depth/attribute limits.
- `src/svg.zig`: SVG document model, `<defs>`, `<g>`, `<use href="#id">` (cycle-guarded), `<clipPath>`, `<linearGradient>`, `<radialGradient>`, `<stop>`, `viewBox` + `preserveAspectRatio`, colors, and inherited presentation attributes.
- `src/transform.zig`: 2D affine 2x3 transform matrix and SVG `transform` list parser (`translate`, `scale`, `rotate`, `skewX`, `skewY`, `matrix`).
- `src/path.zig`: SVG path data, the shapes (`rect`, `circle`, `ellipse`, `line`, `polyline`, `polygon`), and curves as lines, fine enough for the size they are drawn at.
- `src/raster.zig`: walks the tree and draws shapes and clip paths. `src/fill.zig`: polygons to anti-aliased pixels with the `nonzero` and `evenodd` rules. `src/layer.zig`: groups with an opacity.
- `src/stroke.zig`: stroke outlines with caps, joins and dashes. `src/gradient_paint.zig`: gradient colours. `src/bounds.zig`: bounding boxes.
- `src/trig.zig`: sines that are the same on every machine (from musl, see `src/LICENSE.musl`). `src/work.zig`: the limit on the work of a render.

`renderSvg` in `src/root.zig` lists what is not supported.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
