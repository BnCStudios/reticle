# Zig browser verification checkpoint v129

| Pinned inventory | Verified | Total | Percent |
| --- | ---: | ---: | ---: |
| CSS | 2,902 (+13) | 40,514 | 7.16% |
| JavaScript (Test262) | 9,023 (+36) | 53,832 | 16.76% |
| HTML tree construction | 1,956 | 1,973 | 99.14% |

All 13 targeted unchanged flexbox originals match their own original
reference raster in both engines. The next JavaScript cohort adds 36 exact
originals, including 32 newly working and four previously uncounted.
All 17,820 prior diagnostic modes are unchanged on the composed VM source.
Two previously credited HTML originals and six new authored cases match
pinned Chromium, with three scoped negatives; no new HTML suite credit.

The bounded authored fixed-subtree frame matches Chromium exactly, and three
runtime negatives produce no frame. Three authored captured-font wrap
profiles now render but each differs from Chromium by 451 pixels. Those
controls are not the original homepage.

The unchanged Tailwind capture proceeds farther: after the previous fixed
scope failure it now encounters an uncertified computed value. A separate
trace identifies the header-row `gap:calc(var(--spacing) * 8)` as the actual
winning declaration. The original Dashboard still refuses linked-scroll
measure at normalized CSS rule 34. Neither result counts as a new site.

The unchanged original visual gate is **1/10**. Both prior Dashboard
first-frame images and all 2,067 historical replays are byte-identical.
The integrated ReleaseSafe cascade, intake, and layout suite passed 730 tests.

[Twenty cycles](ITERATIONS_V129.md) ·
[Site and authored evidence](../zig-browser-compliance-v5/standards/site-next-blockers-v129/) ·
[Exact pinned evidence](../zig-browser-compliance-v5/standards/spec-checkpoint-v129/).
