# zig-browser-svg-v1

Standalone, bounded, pure-Zig 0.17.1 SVG parser and anti-aliased software rasterizer (`RGBA8888`).

## Modules
- `src/xml.zig`: Bounded XML parser supporting elements, attributes, entities, comments, processing instructions, CDATA, and strict node/depth/attribute limits.
- `src/svg.zig`: SVG document model, `<defs>`, `<g>`, `<use href="#id">` (cycle-guarded), `<clipPath>`, `<linearGradient>`, `<radialGradient>`, `<stop>`, `viewBox` + `preserveAspectRatio`, colors, and inherited presentation attributes.
- `src/transform.zig`: 2D affine 2x3 transform matrix and SVG `transform` list parser (`translate`, `scale`, `rotate`, `skewX`, `skewY`, `matrix`).
- `src/path.zig`: Full SVG path `d` command parser (`M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`, `Q/q`, `T/t`, `A/a` endpoint-to-center arc conversion, `Z/z`), primitives (`rect` w/ `rx`/`ry`, `circle`, `ellipse`, `line`, `polyline`, `polygon`), and bounded adaptive flattening.
- `src/raster.zig`: Analytical scanline anti-aliased `RGBA8888` rasterizer with `nonzero`/`evenodd` fill rules, stroke expansion (caps, joins, dash arrays), linear/radial gradient interpolation, clip paths, and Porter-Duff alpha compositing.
- `src/tests.zig`: Fixture tests, pixel assertions, negative/bounds tests, and `FailingAllocator` OOM sweep.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
