# Zig browser network history

This is a single native process with a persistent, in-memory history of eight
loopback HTTP visits. The executable uses the same pinned Sluice transport as
`zig-browser-runtime-v3`. Each visit parses the received bytes and emits one
revisioned JSON snapshot with a Burin SVG and a named, visible action map
generated from the same frame. Back and Forward repaint the exact bytes stored
at each history entry, issue a fresh revision, and make no network request.
Failed requests and failed paints preserve the last committed state. A new
visit while holding forward history drops that branch; the ninth retained visit
evicts the oldest.

## Build and verify

Use Zig 0.17.1 and Python 3, preserving the relative sibling directories.

```sh
zig build -j2
zig build audit -j2 --summary all
zig build audit -Doptimize=ReleaseSafe -j2 --summary all
```

The tests bind ephemeral loopback fixtures and drive the built stdin/stdout CLI.
To use it interactively, run `zig-out/bin/zig-browser-history` and send one
command per line:

- `goto PORT` fetches only `http://127.0.0.1:PORT/fixture`. The existing
  transport requires HTTP 200 and HTML and caps the response at 16 KiB.
- `back` and `forward` restore prior committed visits.
- `check REVISION ID` validates a handle from the current snapshot, without
  performing an action. IDs are opaque, and handles are process-local.
- EOF ends the process and clears history.

Commands return one JSON record. A successful navigation includes `history`
(zero-based index, length, back and forward availability), the origin port,
revision, viewport, named actions and the SVG. Errors return only an error
name. No history is written to disk. This is not a web cache, general browser
history, action executor, or Chromium comparison: there is no external
navigation, redirect following, multitab session, JS, cookie, or credential
support.
