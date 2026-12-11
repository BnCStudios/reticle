# Inert typed startup lab

This is not a production script or module loader. It takes preexisting,
authenticated HTML bytes and the caller's stable document URL path, parses the
DOM with the actual Zig tree builder, and returns a bounded, ordered owned
roster. The closed profile identifies classic inline and inert JSON declarations,
one inline import map and one module's first explicit namespace-import shape.
The rest of the module is opaque. No scripts run, no network or dependency
graph is attempted, and no browser rendering or site-frame score changes.

The optional detached test positive uses the already held frozen
`https://threejs.org/examples/webgl_geometry_cube.html` (2,085 bytes; the
SHA-256 is enforced in the runner). The fixture is not distributed here.
The authenticated original resolves the first `import * as THREE from 'three';`
prefix to `/build/three.module.js`. This does not establish full module syntax,
a module binding declaration, its external body, import/export linking,
execution, or WebGL. Unverified external script inputs stay held.

Run from the repository root with a local, independently pinned input and
the current repository's parser/DOM roots:

```sh
python3 path/to/this/lab/replay.py \
  --html /path/to/held/frozen.html \
  --zig "$(command -v zig)" \
  --browser-tree zig-browser-html-oracle-v6/src/browser_tree.zig \
  --dom zig-headless/src/dom.zig
```

Add `--verify-only` with just `--html` to check the input identity without a
compiler. The runner only writes inside a temporary directory and removes it
on exit. An optional `--global-cache` selects an existing Zig cache.
