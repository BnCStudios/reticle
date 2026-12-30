# reticle

One web browser, version one, written in Zig 0.17.1: its own HTML, CSS, JavaScript, layout, painting, networking and storage. People and agents use it through the same input path.

## Quick start

### Install the program

**There is no release yet, so these commands end with a 404 until the first binary release is published.** Until then, build the program as shown [below](#build-it).

```sh
# Linux and macOS, into ~/.local/bin
curl -fsSL https://github.com/BnCStudios/reticle/releases/latest/download/install.sh | sh
```

```powershell
# Windows, into %LOCALAPPDATA%\Programs\reticle
irm https://github.com/BnCStudios/reticle/releases/latest/download/install.ps1 | iex
```

```sh
# Without installing, with Node 18 or later; the package is a file of the release and not on npm
npx --yes https://github.com/BnCStudios/reticle/releases/download/v0.1.0/reticle-npm-0.1.0.tgz markdown https://example.org/
```

The installers check the SHA-256 of what they download and never use `sudo`. [`packaging`](packaging/README.md) has their options and a `Dockerfile`.

### Let an agent use it

When `reticle` is installed and in `PATH`, one click or one command adds it as an MCP server:

- Cursor: [add reticle to Cursor](https://cursor.com/install-mcp?name=reticle&config=eyJjb21tYW5kIjoicmV0aWNsZSIsImFyZ3MiOlsibWNwIl19)
- VS Code: [add reticle to VS Code](https://insiders.vscode.dev/redirect/mcp/install?name=reticle&config=%7B%22command%22%3A%22reticle%22%2C%22args%22%3A%5B%22mcp%22%5D%7D)
- Claude Code: `claude mcp add --transport stdio reticle -- reticle mcp`

`reticle mcp --print-config cursor`, `vscode` or `claude-code` prints the same settings with the whole path of the program, which also works when it is not in `PATH`.

### Build it

You need [Zig](https://ziglang.org/download/) 0.17.1. From the root of the repository:

```sh
zig build audit-coverage  # check that every package has a gate
zig build test-html       # run the gate of one package
```

To build the program `reticle` and open a page with it (Zig fetches the pinned dependencies the first time):

```sh
cd reticle-cli
zig build -Doptimize=ReleaseSafe
./zig-out/bin/reticle markdown https://example.org/
```

[`reticle-cli`](reticle-cli/README.md) describes its other commands. Contributors turn on the repository's checks before commits and pushes with `git config core.hooksPath .githooks`.

## Packages

Each package is one directory and offers only what its `src/root.zig` exports. The top of that file sums up its source files, and `zig build audit-map-files` lists every one. Work on different packages, or on different files of one package, does not overlap.

| Package | Holds | Builds on |
|---|---|---|
| `reticle-html` | HTML tokenizer and tree builder | |
| `reticle-css` | CSS parser, values, selectors, animation | |
| `reticle-js` | JavaScript engine | |
| `reticle-exec` | verified numeric leaves and executable memory | |
| `reticle-layout` | block, inline, flex, grid and table layout | |
| `reticle-font` | TrueType reading and glyph raster | |
| `reticle-media` | PNG and JPEG | |
| `reticle-svg` | SVG | css |
| `reticle-net` | URLs, cookies, HTTP cache and network policy | |
| `reticle-fetch` | HTTP and HTTPS requests; the only package that connects to other computers | net, storage |
| `reticle-storage` | cookies, web storage, IndexedDB, Cache API, security policies | |
| `reticle-dom-runtime` | live document, events, focus, forms, observers | html, css, net |
| `reticle-render` | page building, painting, compositing | html, css, font, layout, media, svg |
| `reticle-pdf` | pages as PDF | html, font, layout, render |
| `reticle-devtools` | DevTools protocol, input, accessibility tree | html, css, layout, dom-runtime, render, js |
| `reticle-engine` | the browser: loading, script bridge, sessions | html, css, js, layout, media, net, storage, dom-runtime, render, devtools |
| `reticle-host` | pages from the network and from files, for the programs below | net, storage, fetch, engine |
| `reticle-mcp` | lets agents drive the browser over MCP, with turret | media, storage, dom-runtime, devtools, engine, host |
| `reticle-cli` | the program `reticle`: pages as HTML, Markdown, pictures and PDF, and a server for Puppeteer, Playwright and agents | media, storage, dom-runtime, render, pdf, engine, host, mcp |
| `reticle-window` | desktop window on Windows, with Burin | engine, host |

Evidence: `reticle-wpt` (authored cases, not upstream WPT), `reticle-test262` (original Test262 files, ours and Chrome), `reticle-web-tests` (original web platform tests, ours and Chrome), `reticle-paired` (same pages in our engine and a pinned Chrome), `reticle-scorecard` (one table from those reports), `reticle-release-gates` (which gates exist).

Each package names the packages it builds on in its own `build.zig.zon`, and `audit` fails when that differs from the table. [`placement.zon`](reticle-release-gates/placement.zon) says which packages may open sockets, files and processes. [`reticle-build`](reticle-build/build.zig) turns that list, a name and a list of test files into the module and the steps `test`, `check`, `fmt-check` and `freestanding`, which also work inside the package. `zig build check` finds compile errors in the package and its tests without building or running them.

An older engine line and its receipts were removed after commit `e4b87dbb`; git history keeps them.

## Running the gates

```sh
zig build audit-map                       # list every gate
zig build test-css                        # run one gate
zig build test-release-gates -Dvendor-dir=DIR # find misplaced code and unused imports, in seconds
zig build affected -Dvendor-dir=DIR       # run only the tests that your changes can reach
zig build audit-each -j1 -Dvendor-dir=DIR # run every gate and report every failure
```

Gates run offline. Only the packages marked `vendored` in the registry need `DIR` (default `zig-pkg`): a directory with the pinned jig, Sluice, turret, Punch and Burin packages, each in a folder named after its hash in `build.zig.zon`. A new package needs one line in [`audit_registry.zig`](reticle-release-gates/audit_registry.zig) and one in the table above; until it has both, `audit` fails.

## License

[MIT](LICENSE). Report vulnerabilities as [`SECURITY.md`](SECURITY.md) describes.
