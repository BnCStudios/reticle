# Flat-flow CSS sizing, checkpoint 10

The bounded compositor resolves integer authored percentages against its containing content width (viewport minus the configured outer inset), not against the space left after subtracting the target's own margins, padding and borders. Authored min/max widths use the same basis and box sizing. Maximum clamps the preferred width first; minimum clamps last and wins a conflict.

Design references: [CSS 2.2 §10.3 computing widths](https://www.w3.org/TR/CSS22/visudet.html#Computing_widths_and_margins), [CSS 2.2 §10.4 minimum and maximum widths](https://www.w3.org/TR/CSS22/visudet.html#min-max-widths), and [CSS Sizing Level 3 §3 sizing properties](https://www.w3.org/TR/css-sizing-3/#sizing-properties).

The production implementation is pure Zig. Fractional percentages and fractional used positions/sizes are not quantized silently: the narrower engine rejects them. Auto/intrinsic keywords, percentages in heights, nested layout, broad overflow behavior and browser font metrics are not covered. The paired suite measures exact control border rectangles and authored paint under explicit Chromium resets; it is not a WPT result or a visual-percentage estimate.

## Results

- New sizing cases: **0/15 → 15/15** against Chromium 158.0.8127.107.
- Existing geometry inventory: **19/24 → 20/24**. `CSS-G012` (percentage width) now passes. The four remaining mismatches cover negative margins, fractional dimensions and ordinary block flow without the compositor gap.
- Existing Chromium parity gate: **230/230**, including the 100 CSS observations. Existing integration: **100/100**. The existing pinned CSS reftest passes with zero differing pixels between test and reference within each engine under the local runner.

Reproduce with the previous checkpoint's installed `zig-css-intake` executable and the new one:

```sh
python3 chromium_css_sizing_v10.py --chromium /path/to/chrome-headless-shell \
  --before /path/to/checkpoint-09/zig-css-intake --after /path/to/new/zig-css-intake \
  --output chromium-css-sizing-v10.json
```
