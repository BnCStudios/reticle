# zig-browser-display-v1

Unified, deterministic real-web display pipeline in Zig 0.17.1 built on **Sluice** (loopback HTTP/1.1 transport with SSRF guards and bounded redirects) and **Burin** (instanced display list + SVG export).

## Architecture

1. **`src/url.zig`** — Bounded relative URL resolution (`.`, `..`, root-relative, query stripping, cross-origin rejection).
2. **`src/html.zig`** — Iterative, zero-recursion HTML tokenizer and DOM builder extracting `<title>`, `<style>`, and `<link rel="stylesheet">` references.
3. **`src/css.zig`** — CSS stylesheet parser, selector matcher (tag, `.class`, `#id`, compound, descendant, child `>`, comma lists), specificity cascade, inheritance, UA defaults, and inline `style="..."` support (`display`, `flex-direction`, `justify-content`, `align-items`, `gap`, `margin`, `padding`, `border`, `background-color`, `color`, `font-size`, `font-weight`, `width`/`max-width`/`height`, `overflow`).
4. **`src/layout.zig`** — Iterative bounded layout engine with word-level line wrapping, block/inline/flex flow, scroll viewport clipping, and z-ordered hit-test box tree.
5. **`src/paint.zig`** — Deterministic Burin-ready display list (`rect_fill`, `border`, `clip_push`, `clip_pop`, `text_run`, `image_placeholder` + `burin.instance.Instance` emission + `burin.svg_export.writeSvg`), headless RGBA software rasterizer with 5x7 bitmap font and PPM (`P6`) export, and AI-first shared `SemanticFrame` using the exact same viewport hit-box coordinates.
6. **`src/fetch.zig`** — Multi-resource Sluice loopback HTTP loader (root HTML + bounded redirects + relative external stylesheets) and in-process loopback HTTP/1.1 test server.
7. **`src/pipeline.zig` & `src/main.zig`** — End-to-end driver, built-in page archetypes (`article`, `grid`, `form`), and CLI.

## Usage

```bash
zig build test --summary all
zig build
zig build run -- --demo article --width 800 --height 520 --ppm /tmp/article.ppm --svg /tmp/article.svg
zig build run -- --demo grid
zig build run -- --demo form
zig build run -- --loopback 8080 /
```
