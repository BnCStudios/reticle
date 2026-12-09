# Checkpoint 51: calculated insets and rounded corners

| Suite | Verified | Pinned inventory | Score |
|---|---:|---:|---:|
| WPT CSS | 628 | 40,514 variants | 1.5501% |
| JavaScript Test262, excluding harness self-tests | 5,384 | 53,832 standalone files | 10.0015% |

CSS adds **7 original rendered reftests** and retains **204/204**
previous render passes on the merged browser. Calculated insets pass
4/8 unchanged paired cases (Chromium 8/8); rounded corners pass 3/10
(Chromium 9/10). JavaScript and HTML are unchanged. The CSS 10%
milestone needs another 3,424 unique passes.

The production browser reuses its typed CSS math parser for signed
insets. Font and viewport units resolve in the cascade; percentages
resolve against the actual containing block. Bounded static block-start
placement now works for an absolutely positioned child in a supported
empty, explicit-height containing block. The renderer paints independently
resolved corner radii, scales overlapping curves with one common factor,
and handles rounded background clipping and same-color solid border rings.

Six new authored inset controls matched Chromium pixel-for-pixel.
Independent author controls for corner radii agreed at all 23 sampled
points; four of the six rounded cases differed at curved antialiased
edges. These author controls are not included in the WPT count.
Fractional used position shifts, general static-position layout,
fragmented inline corners, and mixed-color curved borders remain
outside the tested implementation. No new runtime dependency.

Reproduce with the same pinned WPT and Chromium as Checkpoint 50.
Drivers and sealed results: `zig-browser-compliance-v5/standards/goal-css51/`.
Rendered witnesses come from the integrated Debug snapshot CLI. CSS
intake passed 100 ReleaseSafe native and 10 CLI tests.
