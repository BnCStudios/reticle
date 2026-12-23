# Zig browser runtime v3

A single native Zig executable makes one constrained HTTP request through Sluice,
parses and projects the returned page in Zig, and renders one committed frame
through Burin. The JSON snapshot contains the human-readable SVG and a visible
agent action list together, including action names and the rectangles drawn on
the view. The CLI does not launch subprocesses. A failed request or projection
does not produce a partial snapshot.

## Build, verify, and try it

From this directory with Zig 0.17.1 and Python 3:

```sh
zig build -j2
zig build audit -j2 --summary all
zig build audit -Doptimize=ReleaseSafe -j2 --summary all
python3 tests/demo.py zig-out/bin/zig-browser-runtime out
```

Open `out/human-view.svg` and compare it with `out/agent-view.json`. Both
were extracted from the same `out/snapshot.json`. The demo starts a one-shot
local server in its own process. The `audit` step verifies the actual CLI
with real ephemeral loopback connections and parses SVG independently.

The executable takes a decimal port number (1024–65535). It requests only
`http://127.0.0.1:PORT/fixture`. HTTP 200 plus HTML content type is required;
redirects, non-identity content encoding and bodies over 16 KiB are rejected.
It neither executes scripts nor uses credentials. Revision and IDs belong
only to this single snapshot and cannot be compared across invocations.
The output action list is inspection only. There is no action dispatch, session
history, real browser interoperability, CSS intake, or Chromium claim here.
The supported visible subset follows the parent HTML projection and Burin flow
layout. Keep the neighboring modules in the same relative layout when building.

Burin draws text with outlines from DejaVu Sans Bold. They are in the built program and in
the snapshots in `demo/`, and every copy needs [their licence](LICENSE-dejavu.txt).
