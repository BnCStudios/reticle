# Bootstrap Dashboard: next 15 rules after responsive H1

Frozen HTML SHA-256 `d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c`;
Bootstrap CSS SHA-256 `9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d`.
Offsets below are in the original CSS bytes before media flattening. Counts
are static element matches at 1280 px; they are not admission or renderer results.

| Raw offset | Selector | Condition | Matches |
|---:|---|---|---:|
| 6363 | `.h1,h1` | min-width 1200px | 1 |
| 6388 | `.h2,h2` | base | 2 |
| 6453 | `.h2,h2` | min-width 1200px | 2 |
| 6476 | `.h3,h3` | base | 0 |
| 6539 | `.h3,h3` | min-width 1200px | 0 |
| 6565 | `.h4,h4` | base | 0 |
| 6630 | `.h4,h4` | min-width 1200px | 0 |
| 6655 | `.h5,h5` | base | 1 |
| 6680 | `.h6,h6` | base | 1 |
| 6702 | `p` | base | 0 |
| 6736 | `abbr[title]` | base | 0 |
| 6902 | `address` | base | 0 |
| 6967 | `ol,ul` | base | 5 |
| 6991 | `dl,ol,ul` | base | 5 |
| 7032 | `ol ol,ol ul,ul ol,ul ul` | base | 0 |

The preceding base rule at 6297 matches one `<h1 class=h2>`. This element and
the one real H2 match the H2 RFS rule; on the H1 the class branch has greater
specificity than the H1 tag selector. At 1280 px the H2 breakpoint value from
this span is 2rem. There are five UL elements and none has a UL or OL ancestor;
no H3/H4, H3/H4 classes, P, ABBR, ADDRESS, OL, or DL exist in the frozen HTML.
A future mutable/JS-enabled document must not inherit these absence claims.
