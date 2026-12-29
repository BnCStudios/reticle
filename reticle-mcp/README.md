# reticle-mcp

Lets an agent drive the browser over the Model Context Protocol. A client sees three tools, from
[turret](https://github.com/William-BnCRocks/turret): `discover` finds what there is, `exec` runs a
script that calls it, and `resume` goes on with a script that waits. A whole task is one script, and
only what the script returns goes back to the agent.

```
tabs.open({ url: "https://example.org/login" })
let seen = page.observe({})
let user = seen.controls.find(c => c.name == "User")
forms.fill({ at: seen.at, fields: [{ node: user.node, text: "ana" }] })
```

| namespace | tools |
|---|---|
| `tabs` | `open`, `list`, `switch`, `close` |
| `nav` | `goto`, `back`, `forward`, `reload`, `wait` |
| `page` | `observe`, `act`, `scroll`, `screenshot` |
| `read` | `text`, `html`, `markdown`, `evaluate` |
| `forms` | `fill`, `select`, `submit` |
| `cookies` | `list` |

How to embed it is at `Server` in [`src/root.zig`](src/root.zig): `serveStdio` for standard input and
output, `answer` for the body of an HTTP request. A program that listens for HTTP checks `Host`,
`Origin` and who asks before it calls `answer`.

## What a script can rely on

- `page.observe` returns `at`, which names the tab, its document and its revision. An action needs it
  and is refused with the code `Stale` when anything changed since. `forms.fill` with several fields
  checks before each one that it is still the same control.
- A failure has a code to branch on: `Stale`, `Covered`, `Disabled`, `NoTab`, `NotFound`, `Timeout`,
  or for an address that does not load the name of the network error.
- `nav.wait` waits for a text, an element or an address. After `Options.wait_ms` the script is suspended,
  and each `resume` waits as long again. The browser forgets a wait when it ends. One request never
  takes much longer than `Options.request_ms`.
- Texts are cut at `max` bytes (4000 by default), and `next` says where the rest starts. A value from
  `read.evaluate` is not cut but refused, with its size.

## What a page cannot do

- What a page says comes back only as a value that a tool returns, never in the message of an error of
  a tool. The agent is told that it is untrusted. That does not stop an agent that follows it anyway.
- With `hostOptions(.{})` no page reaches a private address or a file.
- The value of a cookie is a secret. A script can pass it to `forms.fill`, on a page that could read
  that cookie itself, and to nothing else. What a tool returns is searched for these values as they are;
  a page or a script that changes them first, for example with `read.evaluate`, gets past that.

## What a script may do

`Options.limits` holds for all scripts of a server, and in the program flags of `reticle mcp` and `reticle serve --mcp` set it. A refused
call does not run, counts for nothing, and fails with a code that the script can catch. What is not clear is
refused, too: a limit that makes no sense, or a tool without an entry in [`src/policy.zig`](src/policy.zig).

| flag | default | code |
|---|---|---|
| `--allow-tool`, such as `read.text` or `read.*` | all | `ToolDenied` |
| `--deny-tool`, which counts more | none | `ToolDenied` |
| `--max-page-loads`, as long as the server lives; raise it for one that runs for months | 100000 | `LoadsDenied` |
| `--calls-per-minute`, which may also come at once | 3000 | `RateDenied` |
| `--max-json-depth` of a message | 32 | an error of JSON-RPC |

- With a pattern that fits no tool, the server does not start.
- A page load is a call of `tabs.open` with an address, `nav.goto`, `back`, `forward`, `reload` or `forms.submit`.
  What a page loads itself, also after `page.act`, does not count.
- They limit the agent, not a page: `read.evaluate` can do what the page can, so deny it as well where a script
  must not click or go elsewhere.

## Limits

- `read.markdown` needs a converter in `Options.markdown`.
- `read.text` leaves out shadow trees.
- `page.screenshot` shows the viewport, not the whole page.

`zig build test` needs the pinned turret package (MIT). Offline, pass `--system DIR` as for the window package.
