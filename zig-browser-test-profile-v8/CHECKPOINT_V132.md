# Zig browser verification checkpoint v132

| Pinned inventory | Verified | Total | Percent |
| --- | ---: | ---: | ---: |
| CSS | 2,930 (+3) | 40,514 | 7.23% |
| JavaScript (Test262) | 9,250 (+83) | 53,832 | 17.18% |
| HTML tree construction | 1,956 | 1,973 | 99.14% |

The CSS advances cover distributed alignment under overflow and text placement
under natural flex sizing. Two float-scope cases still refuse and remain
uncredited. All 25 previous exact pairs held, plus 71 affected retained pairs
(129 distinct fixtures, native SVG byte-identical). JavaScript added pinned
iterator terminal tests for some, every, find, forEach and reduce with old
18,175 raw modes independently retained; see the exact JS retention receipt
for the precise mode count. There is no new HTML tree credit.

Coverage is not proof of website parity. The ten immutable offline scripts-off
captures are still 1/10. Both Bootstrap Dashboard first-frame PNGs are unchanged.
The separate Dashboard linked-scroll probe now reaches CSS rule 361 instead
of 57, but still emits no frame. A neutral authored block SVG anchor matches
Chromium pixel-for-pixel; the original Tailwind capture still emits no frame.
No replacement colors, HTML or CSS count as an original pass.

Integrated style/intake/layout: 753 ReleaseSafe units and 2,067 prior output
records unchanged. See the [CSS architecture audit](../zig-browser-compliance-v5/standards/spec-checkpoint-v132/CSS_ARCHITECTURE.md), [exact standards evidence](../zig-browser-compliance-v5/standards/spec-checkpoint-v132/) and [ten-page replay](../zig-browser-compliance-v5/standards/site-next-blockers-v132/visual.json).
