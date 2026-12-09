# Bootstrap Dashboard: pinned Chromium landmark evidence
Only the frozen public HTML and its two linked CSS responses were routed, at
their original document/resource URLs. Every other request was aborted. Chromium
158.0.8127.107 (binary SHA-256 `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`)
ran offline with the sandbox enabled, JavaScript and service workers disabled,
default light color scheme, scale 1, and a fresh context per width. Coordinates
are CSS pixels from `getBoundingClientRect()` after load, at 800px viewport height
and zero scroll. CSS is real; no HTML or stylesheet rules were removed.
This is **Chromium reference evidence**, not a Zig render.

| Width | Sticky flex header (x,y,w,h) | Sidebar menu (x,y,w,h) | Main (x,y,w,h) | Table (x,y,w,h) | Visible SVG / buttons |
|---:|---|---|---|---|---:|
| 767 | 0, 0, 767, 48 | 767, 0, 400, 800 (fixed/offscreen) | 0, 50, 767, 650.4375 | 12, 174.4375, 743, 510 | 4 / 6 |
| 768 | 0, 0, 768, 48 | 1, 49, 190, 522.890625 | 192, 48, 576, 650.4375 | 216, 172.4375, 528, 510 | 15 / 4 |
| 991 | 0, 0, 991, 48 | 1, 49, 245.75, 522.890625 | 247.75, 48, 743.25, 655.28125 | 271.75, 177.28125, 695.25, 510 | 15 / 4 |
| 992 | 0, 0, 992, 48 | 1, 49, 163.328125, 559.890625 | 165.34375, 48, 826.65625, 655.28125 | 189.34375, 177.28125, 778.65625, 510 | 15 / 4 |
| 1280 | 0, 0, 1280, 48 | 1, 49, 211.328125, 538.890625 | 213.34375, 48, 1066.65625, 659.78125 | 237.34375, 181.78125, 1018.65625, 510 | 15 / 4 |

Visibility count means a positive-size box intersecting the viewport with
computed `visibility:visible` and nonzero element opacity. It is not a pixel,
accessibility or unobscured hit-test assertion. All 80 body table cells meet this
criterion at each measured width. The table has five columns, one header row
and 16 body rows. The input and canvas have 0×0 boxes at all measured widths,
so chart scripting is not part of this static gate. The desktop header
background is `rgb(33, 37, 41)`; the sidebar is `rgb(248, 249, 250)`. The
table has 14px text and 21px line height; the header has 16px text and 24px line
height. The body uses a system font stack.

The document contains 25 SVG roots, 18 symbols, 23 same-document SVG
`use` references, and 24 SVG paths. The visible icons across these widths
depend on 14 different symbols with 19 paths, using both `href` and
`xlink:href`. Those paths use commands `M/m L/l H/h V/v C/c s A/a Z/z`;
two specify `fill-rule`. Layout should retain typed geometry and local
fragment closure rather than treating unvalidated SVG as an output string.

Body hashes (HTML / primary CSS / local CSS):
- `d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c`
- `9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d`
- `36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d`
