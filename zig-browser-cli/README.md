# zig-browser-cli

The program `zig-browser`: the browser without a window, for scripts and for tools of other people.

```
zig-browser serve --port 9222
```

`zig build` puts it into `zig-out/bin`, and `--help` shows its commands.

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
  ([`zig-browser-engine`](../zig-browser-engine)). Sessions are flat. A method that is not there gets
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
  client holds, the page does nothing but listen to `Fetch`.
- Clients hear of the frames of a page and which of them a request is from. They cannot run scripts in
  them yet, or send them to another address.
- A message has at most 16 MiB. Nothing more is read from a client while 64 MiB of its messages wait,
  and a client that leaves 256 MiB unread loses its connection. There are at most 256 connections.

`src/root.zig` is the same as a library: `Server` runs inside another program.
