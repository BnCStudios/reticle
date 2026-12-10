# Checkpoint 90: box sizing and computed spacing

A verified pure-Zig checkpoint after restoring the exact production sources from checkpoint 89. No pinned-suite credit was added.

| Scope | Verified / full frozen inventory | Coverage |
|---|---:|---:|
| CSS WPT variants | 2,753 / 40,514 | 6.80% |
| Test262 originals | 8,354 / 53,832 | 15.52% |
| HTML tree construction | 1,950 / 1,973 | 98.83% |
| Original desktop captures producing a native frame | 0 / 10 | 0% |

- The `-webkit-box-sizing` spelling shares the standard property’s cascade slot and priority. Initial and unset resolve to content-box. Nine authored geometry and full RGB comparisons match pinned sandbox Chromium.
- Deferred padding shorthand and padding/margin longhands evaluate bounded length-typed `calc()` after custom-property substitution. Invalid substituted math resets the winner without reviving lower-priority declarations. Both mixed pixel-and-percent values and unrepresentable fractional geometry remain explicit boundaries. Six authored geometry and full RGB comparisons match Chromium. Direct non-substituted spacing math is not claimed.
- All 212 cascade tests passed. The 2,067 default-profile observations were byte-identical to a rebuild of checkpoint 89: 1,852 frames and 215 expected refusals.
- The untouched [Bootstrap Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) with both pinned stylesheets still stops at the sticky flex header with `UnsupportedPositionScope`. The ten top-level captures yielded zero native frames. No example or Chromium screenshot was substituted.

[Verification receipt](verification-v90.json) · [Test scripts and site receipts](../zig-browser-compliance-v5/standards/spacing-v90/)
