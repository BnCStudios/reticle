# Two native JavaScript embeddings, one fixed fixture

This runs exactly eight built-in JavaScript snippets plus repetitions. It
does not accept a page, script, path, stdin code, or a URL. The Python tool
binds the JavaScriptCore and Duktape native C embedding APIs using the
standard library. No package install, app sign-in, or network is needed.

On the tested x86-64 Linux cloud computer, both of these sonames resolved:
`libjavascriptcoregtk-4.1.so.0` and `libduktape.so.207`. From this directory:

```sh
python3 -B -m unittest -v
python3 -B compare.py
```

The CLI exits 0 only if both embeddings pass the base fixture checks, or
exits 2 with per-engine status if an engine is missing or a check fails.
`report.cloud.json` is the actual run output. The fixture SHA covers every
snippet in the report; the sonames record the ABI, not exact patch versions.

## Observed on the same fixture

| Check | JavaScriptCore | Duktape |
| --- | --- | --- |
| Explicit fixture callback inside a synchronous dispatch function | Enter → callback → leave | Same |
| Second fresh realm sees the first realm's seeded JS global | No | No |
| Controlled throw is reported, then the next evaluation succeeds | Yes | Yes |
| Native Promise continuation | Same-evaluation result is just `sync`; next evaluation sees `sync,microtask` | No built-in Promise in this embedding; both observations are just `sync` |
| Browser host globals | No `document`, `EventTarget`, `queueMicrotask`, timer, or `fetch` | Same |
| Node-style module loader | No `require` | Same |

## What this means for the browser project

JavaScriptCore has a better demonstrated starting point for Promise-using
page code. Its observed built-in jobs do **not** establish browser scheduling
compatibility. Before choosing it, test whether our Zig host can enforce
the desired checkpoint order across callbacks, Promise jobs and rendering.
Duktape passed the synchronous fixture; modern asynchronous pages would
need a Promise implementation and a host-defined job queue. Its smaller API
surface does not itself establish that it is safer or faster.

Both need a new Zig DOM/EventTarget bridge to make this more than a toy
fixture dispatch, including capture/bubble, default actions, mutation, and
application of the revision-stamped permission model. Neither test proves
host task ordering, timer semantics, resource limits, crash recovery across
processes, worker isolation, arbitrary-page support, or portability. Fresh
realms demonstrate JS global separation only, not a security boundary.
No production engine is selected. The next architecture gate should compare
a Zig-owned event loop and tightly scoped bindings, fixed process and
resource budgets, and fail-closed handling through the real browser API.
