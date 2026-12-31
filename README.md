# reticle

One web browser, version one, written in Zig 0.17.1: its own HTML, CSS, JavaScript, layout, painting, networking and storage. People and agents use it through the same input path.

> [!WARNING]
> Whoever can connect to `reticle serve` can read every file and reach every server that this computer can.
> It listens on 127.0.0.1 and refuses requests from web pages. Use `--host` or `--allow-origin` only when everyone
> whom they let in may have that access. Pages run inside the process of `reticle`, without a sandbox of the
> operating system around them. [Security](#security) says more.

## Quick start

### Install the program

<!-- v0.1.0: the release commit removes this paragraph and the one in packaging/README.md. -->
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

The installers check the SHA-256 of what they download and never use `sudo`. [`packaging`](packaging/README.md) has
their options, the systems that a release is tried on, how to remove the program, and a `Dockerfile`.

### Use it

```sh
reticle markdown https://example.org/                         # what the page says, after its scripts
reticle screenshot https://example.org/ --full-page -o page.png
reticle pdf https://example.org/ -o page.pdf
reticle crawl https://example.org/ -j 8 -o pages              # the pages of one site
reticle serve --port 9222                                     # for Puppeteer and Playwright
```

```js
await puppeteer.connect({ browserURL: "http://127.0.0.1:9222" }); // Puppeteer
await chromium.connectOverCDP("http://127.0.0.1:9222"); // Playwright
```

[`reticle-cli`](reticle-cli/README.md) describes these commands and their limits.

### Let an agent use it

When `reticle` is installed and in `PATH`, one click or one command adds it as an MCP server:

- Cursor: [add reticle to Cursor](https://cursor.com/install-mcp?name=reticle&config=eyJjb21tYW5kIjoicmV0aWNsZSIsImFyZ3MiOlsibWNwIl19)
- VS Code: [add reticle to VS Code](https://insiders.vscode.dev/redirect/mcp/install?name=reticle&config=%7B%22command%22%3A%22reticle%22%2C%22args%22%3A%5B%22mcp%22%5D%7D)
- Claude Code: `claude mcp add --transport stdio reticle -- reticle mcp`

`reticle mcp --print-config cursor`, `vscode` or `claude-code` prints the same settings with the whole path of the program, which also works when it is not in `PATH`.

The pages of an agent open no file and no server of this computer or its network unless a flag allows it. What a page
says can still mislead an agent, so [limit its tools](reticle-mcp/README.md#what-a-script-may-do) where that matters.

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

Contributors turn on the repository's checks before commits and pushes with `git config core.hooksPath .githooks`.

## What it can and cannot do

This is a first version. It reads, crawls, pictures and drives many pages, but it is not Chrome.

| Area | Works | Missing |
|---|---|---|
| JavaScript | an interpreter for ES2020 and later, modules, `fetch`, `WebSocket`, `EventSource` | `Intl`, `Atomics`, `SharedArrayBuffer`, WebAssembly |
| Page interfaces | DOM, events, forms, observers, cookies, web storage, IndexedDB | workers and service workers, custom elements, `ReadableStream`, `crypto.subtle`, `Notification` |
| Graphics | block, inline, flex, grid and table layout, SVG, PNG and JPEG | canvas (2D and WebGL), WebGPU, GIF and WebP pictures, `FontFace` |
| Media | | playing sound and video, WebRTC |
| DevTools protocol | what [`serve`](reticle-cli/README.md#serve) lists, for Puppeteer and Playwright | other methods get Chrome's error; no proxies; the mouse does not reach into frames |
| PDF | text that can be selected, links, vector shapes | [`@page`, print styles, headers, tags](reticle-pdf/README.md) |

A site that needs something from the last column may stay empty or incomplete.

## Security

- **Clients have the rights of the user.** A client of `serve` can read files and reach private servers. Never open its
  port to a network that you do not trust, and in a container publish it only on 127.0.0.1.
- **Pages have less.** A public page reaches no private address and no file. Cookies, storage and scripts are kept apart
  by origin. Those checks are code of this program: all pages share one process, so an error in it can break them. Open
  pages that you do not trust in a container or a virtual machine that has nothing to lose.
- **`--profile privacy`** takes cookies and storage from other sites inside a page and sends no `Referer` to them. It does not
  hide your address or prevent fingerprinting. [`reticle-cli`](reticle-cli/README.md#profiles) has the details.
- **No code is made at run time.** The program interprets JavaScript and never asks for executable memory. The native
  backend, `reticle-exec`, is an experiment that no program here contains. Every command takes `--no-jit`, which will
  keep such a backend off should a later version have one, and today changes nothing.

[`SECURITY.md`](SECURITY.md) says which versions get fixes and how to report a vulnerability in private.

## Packages

Each package is one directory and offers only what its `src/root.zig` exports. The top of that file sums up its source files, and `zig build audit-map-files` lists every one. Work on different packages, or on different files of one package, does not overlap.

| Package | Holds | Builds on |
|---|---|---|
| `reticle-html` | HTML tokenizer and tree builder | |
| `reticle-css` | CSS parser, values, selectors, animation | |
| `reticle-js` | JavaScript engine | |
| `reticle-exec` | verified numeric leaves and executable memory; an experiment that no program contains | |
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
| `reticle-window` | desktop browser on Linux, macOS and Windows, with Burin | storage, layout, dom-runtime, render, engine, host |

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
