# Zig browser interaction proof

A local form exposes the same interaction state to the visible page and the
agent-facing controller. The WASM core rejects an action when its observed
target has since been replaced. This is a synthetic compatibility proof, not an
HTML/CSS/JS engine or a production credential boundary.

Requires Zig 0.17.1, Node.js 22+, and Python 3. Run native and controller tests, check
formatting, and build the demo:

```sh
zig build audit -j2 --summary all
```

Serve the demo over loopback (rather than opening `file:` directly):

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory zig-out/demo
```

Open <http://127.0.0.1:8000/>. Confirm once with the pointer, once with keyboard
focus and Enter, and once with the agent controller, reloading between runs.
The demo does not submit to a server or use real credentials.

To exercise the agent path, run in the demo page's developer console:

```js
const before = volunteerDemo.observe()
volunteerDemo.invoke(before.generation, before.actions[0].id) // 0: confirmed
```

To check staleness, reload, observe again, click **Replace control**, then
invoke that old observation. It returns 1 and leaves the shift unconfirmed.
Observe again and the new action can confirm it.

For a single file that also works offline, use `zig build portable -Doptimize=small`
and open `zig-out/volunteer-demo.html`.
