# Zig browser verification checkpoint v125

| Pinned inventory | Verified | Total | Percent (rounded) |
| --- | ---: | ---: | ---: |
| CSS | 2,835 (+4) | 40,514 | 7.00% |
| JavaScript (Test262) | 8,909 (+9) | 53,832 | 16.55% |
| HTML tree construction | 1,956 (unchanged) | 1,973 | 99.14% |

## Verified changes

- Native Zig now fetches an authored loopback HTML document and its linked
  stylesheet and matches Chromium pixel for pixel at six host-programmatic
  scroll positions. Twelve unsupported cases emit no snapshot. This is not
  real-site or physical wheel input; the separate authored physical wheel
  proof also still passes all six frames.
- Empty in-flow inline-blocks in a supported cohort now use measured
  baseline, spacing, wrapping, and following-block geometry. An authored
  production raster is identical to Chromium. Direct flex/grid and bounded
  out-of-flow legacy inline-blocks use standards blockification.
- Four original CSS flexbox reftests match their own unchanged references
  in both engines. Of 696 distinct pinned candidate inputs, 133 now produce
  native snapshots versus 40 before; these snapshots are not pass credit.
- Object iterable consumers and accessors add nine exact Test262 originals
  and retain 17,646 preceding raw modes. An authored abrupt done-getter
  case exposes a Chromium cleanup divergence; no credit for that case.
- Native HTML parser-tree tests now classify explicit classic script MIME
  types and recognized inert data blocks without applying a script callback
  to inert contents. Authored controls are separate from the pinned count.

The unchanged Tailwind capture advances to normalized rule 3957 from 3835
without rendering. The ten original offline scripts-off captures remain
**1/10**: only Bootstrap Dashboard; both prior first-frame PNGs are unchanged.
Native linked Dashboard scroll still refuses. All 2,067 historical replays
are byte-identical. The integrated ReleaseSafe cascade, intake and layout
suite passed 689 tests, plus the scoped VM and HTML suites.

[Site and authored receipts](../zig-browser-compliance-v5/standards/site-next-blockers-v125/)
 · [Pinned test evidence](../zig-browser-compliance-v5/standards/spec-checkpoint-v125/).
