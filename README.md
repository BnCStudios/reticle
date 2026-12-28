# browser2dot0

One web browser, version one, written in Zig 0.17.1: its own HTML, CSS, JavaScript, layout, painting, networking and storage. People and agents use it through the same input path.

## Quick start

You need [Zig](https://ziglang.org/download/) 0.17.1. From the root of the repository:

```sh
zig build audit-coverage  # check that every package has a gate
zig build test-html       # run the gate of one package
```

To build the program `zig-browser` and open a page with it (Zig fetches the pinned dependencies the first time):

```sh
cd zig-browser-cli
zig build -Doptimize=ReleaseSafe
./zig-out/bin/zig-browser markdown https://example.org/
```

[`zig-browser-cli`](zig-browser-cli/README.md) describes its other commands. Contributors turn on the repository's checks before commits and pushes with `git config core.hooksPath .githooks`.

## Packages

Each package is one directory and offers only what its `src/root.zig` exports. The top of that file sums up its source files, and `zig build audit-map-files` lists every one. Work on different packages, or on different files of one package, does not overlap.

| Package | Holds | Builds on |
|---|---|---|
| `zig-browser-html` | HTML tokenizer and tree builder | |
| `zig-browser-css` | CSS parser, values, selectors, animation | |
| `zig-browser-js` | JavaScript engine | |
| `zig-browser-layout` | block, inline, flex, grid and table layout | |
| `zig-browser-font` | TrueType reading and glyph raster | |
| `zig-browser-media` | PNG and JPEG | |
| `zig-browser-svg` | SVG | |
| `zig-browser-net` | URLs, cookies, HTTP cache and network policy | |
| `zig-browser-fetch` | HTTP and HTTPS requests; the only package that connects to other computers | net, storage |
| `zig-browser-storage` | cookies, web storage, IndexedDB, Cache API, security policies | |
| `zig-browser-dom-runtime` | live document, events, focus, forms, observers | html, css, net |
| `zig-browser-render` | page building, painting, compositing | html, css, font, layout, media, svg |
| `zig-browser-devtools` | DevTools protocol, input, accessibility tree | html, css, layout, dom-runtime, render, js |
| `zig-browser-engine` | the browser: loading, script bridge, sessions | html, css, js, layout, media, net, storage, dom-runtime, render, devtools |
| `zig-browser-host` | pages from the network and from files, for the programs below | net, storage, fetch, engine |
| `zig-browser-mcp` | lets agents drive the browser over MCP, with turret | media, storage, dom-runtime, devtools, engine, host |
| `zig-browser-cli` | the program `zig-browser`: pages as HTML, Markdown and pictures, and a server for Puppeteer, Playwright and agents | media, storage, dom-runtime, render, engine, host, mcp |
| `zig-browser-window` | desktop window on Windows, with Burin | engine, host |

Evidence: `zig-browser-wpt` (authored cases, not upstream WPT), `zig-browser-test262` (original Test262 files, ours and Chrome), `zig-browser-web-tests` (original web platform tests, ours and Chrome), `zig-browser-paired` (same pages in our engine and a pinned Chrome), `zig-browser-scorecard` (one table from those reports), `zig-browser-release-gates` (which gates exist).

Each package names the packages it builds on in its own `build.zig.zon`, and `audit` fails when that differs from the table. [`placement.zon`](zig-browser-release-gates/placement.zon) says which packages may open sockets, files and processes. [`zig-browser-build`](zig-browser-build/build.zig) turns that list, a name and a list of test files into the module and the steps `test`, `check`, `fmt-check` and `freestanding`, which also work inside the package. `zig build check` finds compile errors in the package and its tests without building or running them.

An older engine line and its receipts were removed after commit `e4b87dbb`; git history keeps them.

## Running the gates

```sh
zig build audit-map                       # list every gate
zig build test-css                        # run one gate
zig build test-release-gates -Dvendor-dir=DIR # find misplaced code and unused imports, in seconds
zig build audit-each -j1 -Dvendor-dir=DIR # run every gate and report every failure
```

Gates run offline. Only the packages marked `vendored` in the registry need `DIR` (default `zig-pkg`): a directory with the pinned jig, Sluice, turret, Punch and Burin packages, each in a folder named after its hash in `build.zig.zon`. A new package needs one line in [`audit_registry.zig`](zig-browser-release-gates/audit_registry.zig) and one in the table above; until it has both, `audit` fails.

## License

[MIT](LICENSE). Report vulnerabilities as [`SECURITY.md`](SECURITY.md) describes.
