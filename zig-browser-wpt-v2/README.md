# zig-browser-wpt-v2

Standalone pure-Zig 0.17.1 real-web conformance, visual-regression, and micro-benchmark harness covering 125+ zero-XFail cases across:

- **HTML5 Parsing & Tree Construction** (`zig-browser-html-v2`)
- **CSS Cascade, Specificity, Selectors L4, `@media` L4, `@supports`, Shorthands, `calc()` & Custom Properties** (`zig-browser-css-v2`)
- **Layout Geometry** (`zig-browser-layout-v2`)
- **SVG + Render Pixel Assertions** (`zig-browser-svg-v1`, `zig-browser-render-v2`: `box-shadow`, `opacity` group compositing, `radial-gradient`, `dashed`/`dotted` borders)
- **Test262-Style JS Engine, Bounded RegExp & Web Stdlib** (`zig-browser-js-v2`: RFC 8259 `JSON`, `Object`, `Array`/`String`, `URL`/`URLSearchParams`, deterministic `Date.now()`)
- **DOM Runtime, MutationObserver, Focus/Tabindex & Forms** (`zig-browser-dom-runtime-v2`)
- **Storage, Origin Isolation & Security Boundaries** (`zig-browser-storage-v2`)
- **DevTools Protocol (CDP)** (`zig-browser-devtools-v2`)
- **5 Realistic Multi-Component Full-Page Fixtures** (end-to-end HTML + CSS + inline SVG -> deterministic PNG)

## Usage

```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build run
zig build run -Djson=true
zig build fmt-check
zig build freestanding
```
