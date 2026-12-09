# Checkpoint 21: opaque HSL and HWB colors in the renderer

The Zig cascade can resolve absolute, opaque `hsl()`, `hsla()`, and
`hwb()` in its sRGB paint path. Legacy and modern syntax use the correct
separators, modern channel syntax accepts numbers or percentages, and
hue normalizes across degrees, turns, radians and gradians. Negative
HSL saturation clamps to zero. HWB mixtures with white plus black at or
above 100% normalize to gray. Color conversion keeps percentage precision
until the final RGB byte rounding, including exact half-channel ties.

The implementation follows the covered portions of
[CSS Color 4 HSL](https://www.w3.org/TR/css-color-4/#the-hsl-notation) and
[CSS Color 4 HWB](https://www.w3.org/TR/css-color-4/#the-hwb-notation).
Translucency, missing components, relative colors, color math and
out-of-gamut HSL still require further work; this is not full CSS Color 4.

## Verification method

Three verified WPT source files supply literal strings and expected
values. Their original scripts are not executed. The driver measures
the expected opaque value from pinned Chromium's computed style and
checks the bytes of native foreground glyph and background paint.
Explicitly invalid inputs have a separate rejection lane. Other
cases are listed as outside the current projection, not passes.
The full sealed static reftest category with HSL or HWB in its test name
is evaluated separately against both engines, including non-color
limitations. These cases can overlap with the wider static shards.

The strict profile matched **1,915/1,915** eligible opaque entries
(previous desktop: **0/1,915**) and kept all **23** invalid inputs
rejected. Of 3,842 source records, 1,884 are outside the opaque sRGB
projection and 20 are outside the literal projection; those are not
passes. The separate **42** full static reftests remain unscored in Zig.
Chromium matched the published relationship on 40 of those 42. The
native failures still include unsupported CSS values and properties,
notably font-relative lengths in the original HSL swatches. These
42 are not counted as additional color passes.

From this directory, through the Zig test profile:

    zig build test-cylindrical-colors -Dstrict=true \
      -Dchromium=/path/to/chrome-headless-shell \
      -Dwpt-git=/path/to/pinned/wpt -Dwpt-source=/path/to/pinned/wpt/source \
      -Dstyled-baseline=/path/to/v20/zig-styled-browser \
      -Dstyled-candidate=/path/to/v21/zig-styled-browser

The production renderer remains pure Zig, with no new dependency.
No live site captures or replay results are included in these counts.
