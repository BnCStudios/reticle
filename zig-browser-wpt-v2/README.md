# zig-browser-wpt-v2

Standalone pure-Zig 0.17.1 visual-regression and micro-benchmark harness with 179 hand-written cases. It executes no upstream WPT or Test262 files and makes no Chromium comparisons. The cases cover:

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
zig build run -Ddeterministic   # -Dparity is the older name
zig build update-baseline       # rewrite src/baseline_scorecard.json
zig build verify-refs -Dwpt-source=<wpt checkout> -Dtest262-source=<test262 checkout>
zig build fmt-check
zig build freestanding
```

`src/baseline_scorecard.json` must equal the scorecard the current cases produce, byte for byte; `zig build test` and `zig build run` fail and name the first differing line otherwise. After an intended change, run `zig build update-baseline` and review the diff. It refuses to write a baseline while any case fails.

Some rows carry a `related_upstream` file. It is a pointer for readers to a WPT or Test262 file on a nearby topic, not a claim that the case was derived from that file or covers what it tests. `verify-refs` checks only that each file exists at the pinned revision with the recorded blob ID, and refuses a checkout whose commit is not the pin or cannot be read (linked worktrees and exported trees included).
