# Native computed physical and logical border colors

Physical four-sided and logical two-sided setters compute the actual
color components before folding equivalent sides in computed CSSOM.
A bare currentcolor retains its contextual identity through explicit
inheritance and resolves against the exposed node. The existing
single-side color evaluator remains in use, including color-mix(),
relative color and prior error behavior; side writes can now follow
prior writes in the same border-color family. Unrelated setup,
opaque shorthand history and unresolved nested currentcolor in aggregate
shorthands refuse; no style painting or cross-axis cascade claim.

Pinned untouched WPT: three original files, 24/24 assertions and
stable CSSOM round-trips against Chromium Headless 158.0.8127.107.
There are 13 matching independent controls and two expected holds,
plus 336/336 byte-identical existing longhand native contexts. Pure
Zig ReleaseSafe CSSOM: 107/107. No native image/layout parity claimed.
The three verified originals raise pinned CSS to 2,983/40,514 (7.36%) after
integrated release checks.
