# Checkpoint 180: detached storage and raster for diagonal CSS gradients

A bounded, opaque four-direction diagonal gradient now resolves live
color variables and pixel-length stops, and paints in native Zig.
Authored bytes, computed recipes and realized frame paint have separate
lifetimes. The frame owns a bounded recipe reservoir instead of copying
a full recipe into every potentially inactive style/background slot.
The runtime's pre-existing stack configuration is unchanged. Pool
exhaustion, transparency, unproved geometry and compositing fail closed.

Eight authored frames match pinned Chromium pixel for pixel, including
605×580 at two origins across compositor tiles. One color-override
case differs from Chromium by one blue-channel value on 11/17,250
pixels. Six unsupported cases return zero bytes. This is not general
color or raster parity. The device-phase rule is scoped to the pinned
DPR1 software reference. Transformed/filtered/rounded or clipped groups
remain unproved here. The supplemental unchanged Vercel replay still
refuses without producing a frame.

The unchanged, 1280×800 scripts-off canonical set remains **1/10**.
Both Bootstrap PNGs and **2,067** historical outcomes are unchanged.
The three-fixture smoke passes the ordinary launch before the full
replay; the primary native checks pass 340 cascade, 354 intake,
120 layout. Pinned standards: CSS **2,930/40,514 (7.23%)**,
JS **9,250/53,832 (17.18%)**, HTML tree **1,956/1,973 (99.14%)**.
