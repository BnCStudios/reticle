# Checkpoint 66: scoped feature queries and ordered author layers

[Same ten URLs and actual screenshots](../visuals/checkpoint-66/README.md).

| Pinned suite | Verified | Change |
| --- | ---: | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) | +3 |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) | Unchanged |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) | Unchanged |

All 2,464 previous CSS passes replayed. The three additions are complete
unchanged CSSOM layer variants, not authored screenshots or partially
passing files. The separate `layer-basic.html` case retains 66 of 68
native observations and is not a verified variant. Zig ran the bounded
CSSOM adapter; pinned Chromium ran the unchanged testharness files.

The certified static path now uses document-order author layers in inline
and linked sheets. It preserves nested and anonymous layer ordering, normal
and reversed important precedence, and inline styles. The layer rank is part
of the certificate. Unmodeled layer syntax, layered keyframes and unproved
feature queries are not treated as supported. Actual cursor/scroll capability
queries remain guarded; unrelated stylesheet text no longer poisons them.

`https://react.dev/` and `https://tailwindcss.com/docs/installation/using-vite`
each reach a more specific blocker with the same archived HTML and pinned CSS.
The top-level-only benchmark remains 0/10, and the separate black static
frame on `https://threejs.org/examples/webgl_geometry_cube.html` is not a
working WebGL demo.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css66/release-css-progress.json) ·
[Exact layer proof](../zig-browser-compliance-v5/standards/goal-css66/layer-wpt.json).

Verified ReleaseSafe: 159 cascade and 148 intake tests. The final renderer is
SHA-256 `99d1971f429dd7fe641a814cfd28ab34e702d04f84b6facc8c0142f376812c72`.
