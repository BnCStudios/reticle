# Zig browser verification checkpoint v123

| Pinned inventory | Verified | Total | Percent |
| --- | ---: | ---: | ---: |
| CSS | 2,831 | 40,514 | 6.99% |
| JavaScript (Test262) | 8,900 | 53,832 | 16.53% |
| HTML tree construction | 1,956 | 1,973 | 99.14% |

CSS adds one exact Typed OM numeric parsing original (native projection, not a
general browser JavaScript binding) and five newly verified existing WPT
reference relationships. JavaScript adds 14 exact originals covering
Map.groupBy and Array.from iterable behavior. HTML coverage is unchanged.

A separate native preflight of 7,882 distinct SHA-pinned fixture inputs
(4,716 original pairs) yielded 1,047 snapshots and 6,835 unsupported refusals
with no process failures or timeouts. This is diagnostic coverage, not a
conformance count; its report identifies the preflight renderer separately.

The combined renderer retained 2,067 historical outputs byte-for-byte and
passed 663 ReleaseSafe unit tests. One persistent native Zig session on an
offline authored page matched six Chromium wheel-event frames pixel for pixel,
including sticky positioning, clamping and returning to the top. This is not
live-site scrolling. The ten-site offline visual gate still has one nonblank
native frame, on the unchanged Bootstrap Dashboard, with scripts disabled.
The Dashboard's scroll receipt is Chromium-only. The archived homepage and
Tailwind replay advance to later blockers but neither emits a frame.

Evidence: [site replays](../zig-browser-compliance-v5/standards/site-next-blockers-v123/)
and [pinned test receipts](../zig-browser-compliance-v5/standards/spec-checkpoint-v123/).
