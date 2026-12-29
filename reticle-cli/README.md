# reticle-cli

The program `reticle`: the browser without a window, for scripts and for tools of other people.

```
reticle html https://example.org/
reticle markdown page.html --json -o page.json
reticle screenshot example.org --full-page -o page.png
reticle pdf example.org -o page.pdf
reticle serve --port 9222
reticle mcp
reticle version
```

[`packaging`](../packaging/README.md) installs it.

`zig build` puts it into `zig-out/bin`, and `--help` shows its commands. `zig build
-Doptimize=ReleaseSafe -Dtarget=x86_64-linux-musl` makes one file that needs nothing else.

## `html`, `markdown`, `screenshot`, `pdf`

They open one address or file, let it load and run its scripts until it is settled, and end. Errors and
notes go to standard error. The exit code is 0 when there was a page, whatever its server said about it, 1
when there was none, and 2 for a mistake in the arguments. `--json` tells the address, the title and the
status as well.

Markdown has headings, lists, links with whole addresses, tables, code and images. What is not displayed is
left out. A table whose cells hold more than a line becomes text, as Markdown has no such tables.

`pdf` lays the page out for the width of the paper, A4 or `--format letter`, and does not cut lines or
pictures. Its text can be selected and searched, links work, and the same page gives the same file each time.
[`reticle-pdf`](../reticle-pdf/README.md) says what is missing.

## `serve`

Puppeteer and Playwright connect to it as they connect to Chrome:

```js
const browser = await puppeteer.connect({ browserURL: "http://127.0.0.1:9222" });
const browser = await chromium.connectOverCDP("http://127.0.0.1:9222");
```

- It answers `/json/version`, `/json/list`, `/json/new` (`PUT`), `/json/activate` and `/json/close`, and
  has the WebSockets `/devtools/browser/ID` and `/devtools/page/ID`. With `--port 0` it takes any free
  port. The first line on standard error says which.
- `Browser.*`, `Target.*` and `Storage.*Cookies` are answered here, everything else by the page
  ([`reticle-engine`](../reticle-engine)). Sessions are flat. A method that is not there gets
  Chrome's error.
- Each browser context has its own thread and cookies. The pages of one context share both.
- Whoever can connect can read every file and reach every server that this computer can. So it listens
  on 127.0.0.1 unless `--host` says otherwise, and refuses requests from web pages: those with an
  `Origin` that `--allow-origin` does not name, those that a browser marks as coming from another site,
  and those whose `Host` is neither an address nor `localhost`.
- One session at a time can decide about the requests of a page with `Fetch`, also about their answers and
  about names and passwords (`Basic` only). Another address goes the way of a redirect: the page sees it, and
  its policies, its reach and CORS hold for it. A request that waits for the client takes one of the places
  for open requests, of which a page has 16, and 6 for one server. While a script waits for a file that the
  client holds, the page does nothing but listen to `Fetch` and `IO`.
- Clients hear of the frames of a page and which of them a request is from. They can send a frame to
  another address, for which the policies of the document around it hold. The mouse does not reach into
  a frame yet.
- A message has at most 16 MiB. Nothing more is read from a client while 64 MiB of its messages wait,
  and a client that leaves 256 MiB unread loses its connection. There are at most 256 connections.

## `mcp`

`reticle mcp --print-config cursor` prints the settings with which Cursor starts this program, as the JSON of its
`mcp.json`, and does not start. On standard error it says where they belong, and a link that adds them. `vscode` and
`claude-code` do the same for those, the latter with a command instead of a link. Other flags, such as `--files`,
become a part of the settings.

Agents that use the [Model Context Protocol](../reticle-mcp) start `reticle mcp` and talk to it over
standard input and output, or send their messages to `http://127.0.0.1:9222/mcp` when `serve` was started
with `--mcp`. Both take the same flags that [limit the scripts](../reticle-mcp/README.md#what-a-script-may-do),
such as `--deny-tool` and `--max-page-loads`. Agents over HTTP share their tabs and these limits. Their pages open no file and no server of this computer or
its network unless a flag allows it.

`src/root.zig` is the same as a library: `Server` runs inside another program.
