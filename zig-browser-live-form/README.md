# Live form demonstration

This local demo links the existing Zig HTML parser into the interaction core.
The human-visible controls and the agent action list use the same parsed page
state. It does not navigate the open web, execute page scripts, submit data,
or use real credentials.

Keep this directory beside `zig-headless`. Requires Zig 0.17.1, Node.js 22+,
and Python 3.

```sh
zig build audit -j2 --summary all
zig build portable
```

Open `zig-out/volunteer-live-form.html` for the offline demo, or serve
`zig-out/demo` on loopback:

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory zig-out/demo
```

The native projection CLI reads one bounded HTML document from stdin and
emits a revisioned JSON view without mutating a browser session:

```sh
printf '<button>Join</button>' | zig-out/bin/zig-live-form snapshot
```
