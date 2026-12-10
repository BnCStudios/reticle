# Ordinary-block sticky snapshots

This static profile computes the sticky shift after ordinary flow layout, before
paint. Siblings keep their original geometry. The sticky box is constrained by
both the nearest proved scrollport and its containing block. In this bounded
path, overflow:hidden creates an unscrolled internal scrollport; overflow:clip
does not. Hidden and clip ancestors must contain their paintable descendants,
so this is not a general clipping renderer. No input event, script, history
restoration, or inner scroll offset is accepted.

The regular first-frame profile accepts supported sticky geometry. For a
controlled independent scroll snapshot use:
```sh
zig-styled-browser snapshot --certify-static --standards-body-flow \
  --sticky-scroll-snapshot --viewport 180 120 --scroll 100 < fixture.html
```

The byte report uses pinned Chromium 158.0.8127.107, scripts disabled, native
SVG rasterized only for pixel comparison. It covers flow, top/bottom and
overconstrained insets, negative and percentage inset lengths, nonzero viewport
scroll, both hidden and clip ancestors, border/padding effects on the nearest
hidden scroller, and stacking order. Authored comparisons are not official WPT
passes. This feature does not expose a sticky action or claim sticky hit tests;
the Chromium hit probe is diagnostic only. Horizontal stickiness, nested
positioned descendants, arbitrary inner clip effects and scroller offsets,
scrollbars, flex/grid/tables, mixed positioning and nonzero sticky margins are
outside the current proof.

The padded-scrollport behavior is checked independently against
[Chromium's constraining rectangle](https://chromium.googlesource.com/chromium/src/+/7fd899d5a04be3d0bc63df3df4fb4ea3dcfc370b/third_party/blink/renderer/core/layout/layout_box.cc#4327)
and the pinned original `position-sticky-overflow-padding.html`; that
scripted WPT is not credited. See
[CSS Positioned Layout](https://drafts.csswg.org/css-position-3/#sticky-pos)
and [CSS Overflow](https://drafts.csswg.org/css-overflow-3/#overflow-properties).
