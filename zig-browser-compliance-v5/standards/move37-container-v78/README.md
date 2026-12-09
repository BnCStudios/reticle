# Move 37: independent container-size dependency proof

At a fixed 1280×800 viewport, an authored nested same-name container fixture
runs through six revisions. The native Zig test uses real layout content-box
measurements, a generation-bound dependency worklist, the native cascade,
and a small opaque rectangle rasterizer. Its only inputs are the authored
fixture parameters. Chromium is a separate offline oracle, not an engine
dependency or a source of native widths.

**Six of six complete RGB frames matched**, along with five bounds per frame,
computed colors, selected nearest containers and fresh hit targets. On each
of the three size-only revisions, the worklist reevaluated one of two query
edges, **3 vs. 6** in total. This is query work only, not a claim about total
frame cost: cascade, layout and raster still rerun in this witness. Switching
the nearest eligible container starts a new topology generation.

A stale click is refused. The same physical point genuinely hits a different
element after resize in the reference. Injecting an inconsistent final
geometry witness kept the previous native frame, action target and committed
worklist revision intact.

| Reference image | What changed |
| --- | --- |
| ![Cold wide reference](01-cold_wide.png) | Both eligible containers start wide |
| ![Inner resize reference](02-resize_inner_only.png) | Inner changes size, outer stays fixed |
| ![Outer fallback reference](03-near_ineligible_falls_back.png) | Inner becomes ineligible, so the query selects the outer box |

These are Chromium reference images. The native RGB hashes are identical in
the [sealed comparison](joined-proof.json); the reference images are not
substituted for native output.

## Reproduce

Run from a checkout with the checkpoint 77 production sources:

```sh
bash zig-browser-compliance-v5/standards/move37-container-v78/reproduce.sh \
  . /path/to/zig-0.17.1 /path/to/chrome-headless-shell /path/to/proof-output
```

The test wrapper needs Python, Playwright and Pillow. The native path uses
only Zig. The wrapper checks exact base layout/cascade source SHA-256, copies
both modules into a fresh temporary directory, applies the test-only patch
there, and compares fresh results to the sealed native rows. It never edits
the checkout. Chromium is offline and pinned to the recorded SHA-256.

The separate [authored-rule plan](rule-plan/exact-inputs.json) records exact
offsets and SHA-256 for two captured public stylesheet groups. The fragments
are not included. A local holder of the exact bytes can invoke
`extract.py OUTPUT_DIRECTORY EXACT_TAILWIND_CSS EXACT_VERCEL_CSS` in that
directory without contacting either site. The Zig planner preserves ordered
spans and enclosing layer/media context; its [pinned receipt](rule-plan/chromium.json)
confirms the two and eight original child rules. It is not connected to
first-frame rendering in this checkpoint.

## Boundary

Textless, whole-pixel authored fixture, not full text layout, a general
production painter, active browser CSSOM, or arbitrary container syntax.
No production engine paths were changed. Neither
https://tailwindcss.com/docs/installation/using-vite nor https://vercel.com/
is claimed to render. The next production bridge must connect the verified
rule plan and real qualifying ancestor sizes without flattening away query
scope, and retain refusal on unresolved live rules.
