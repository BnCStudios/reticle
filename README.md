# browser2dot0

One web browser, version one, written in Zig 0.17.1: its own HTML, CSS, JavaScript, layout, painting, networking and storage. People and agents use it through the same input path.

## Packages

Each package is one directory and offers only what its `src/root.zig` exports. The top of that file says which source file holds what. Work on different packages, or on different files of one package, does not overlap.

| Package | Holds | Builds on |
|---|---|---|
| `zig-browser-html-v2` | HTML tokenizer and tree builder | |
| `zig-browser-css-v2` | CSS parser, values, selectors, animation | |
| `zig-browser-js-v2` | JavaScript engine | |
| `zig-browser-layout-v2` | block, inline, flex, grid and table layout | |
| `zig-browser-font-v1` | TrueType reading and glyph raster | |
| `zig-browser-media-v1` | PNG and JPEG | |
| `zig-browser-svg-v1` | SVG | |
| `zig-browser-net-v1` | URLs, HTTP client, HTTP cache | |
| `zig-browser-storage-v2` | cookies, web storage, IndexedDB, Cache API, security policies | |
| `zig-browser-dom-runtime-v2` | live document, events, focus, forms, observers | html, css, net |
| `zig-browser-render-v2` | page building, painting, compositing | html, css, font, layout, media, svg |
| `zig-browser-devtools-v2` | DevTools protocol, input, accessibility tree | dom-runtime, render, js |
| `zig-browser-engine-v2` | the browser: loading, script bridge, sessions | all of the above |
| `zig-browser-window-v1` | desktop window on Windows, with Burin | engine |

Evidence: `zig-browser-wpt-v2` (authored cases, not upstream WPT), `zig-browser-test262-v1` (original Test262 files, ours and Chrome), `zig-browser-paired-v1` (same pages in our engine and a pinned Chrome), `zig-browser-scorecard` (one table from those reports), `zig-browser-release-gates` (which gates exist).

An older engine line and its receipts were removed after commit `e4b87dbb`; git history keeps them.

## Running the gates

```sh
zig build audit-map                       # list every gate
zig build test-css-v2                     # run one gate
zig build audit-each -j1 -Dvendor-dir=DIR # run every gate and report every failure
```

Gates run offline. Only the window package needs `DIR`: a directory with the pinned Burin package in a folder named after its hash in `build.zig.zon` (default `zig-pkg`). A new package needs one line in [`audit_registry.zig`](zig-browser-release-gates/audit_registry.zig); until it has one, `audit` fails.
