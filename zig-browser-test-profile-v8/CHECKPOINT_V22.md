# Checkpoint 22: relative media thresholds and viewport ranges

The bounded screen-media parser accepts decimal `px`, `em` and `rem`
for width and height, including signed lengths and unitless zero. Media
`em` and `rem` resolve against the profile's initial 16px setting rather
than a document's author font size. Single comparisons can put the
feature on either side. Ordered chains and equality preserve whether
a bound is inclusive, and unsupported operators or malformed directions
remain explicit. No new production dependency.

This covers part of [Media Queries Level 5](https://www.w3.org/TR/mediaqueries-5/#units)
and [its range grammar](https://www.w3.org/TR/mediaqueries-5/#mq-range-context).
It does not claim support for nested boolean syntax, device features,
font glyph units, CSS math, or geometry using `em`/`rem` inside normal
style declarations. In particular, the three-basis reference fixture
measures (in Chromium only) 32/24/36px root/parent/child font sizes,
72×64px button geometry, and a 40em media change at 640, not 1280. Those
geometry values are reference evidence for future native work, not Zig passes.

## Evidence and reproduction

The paired viewport profile paints authored button fixtures with the
same stylesheet bytes on both engines. Chromium additionally sets a
different root font size by DOM to verify that media queries remain
independent of it. The output helper samples actual native SVG paint.
All **42** rendering comparisons matched pinned Chromium (the v21
baseline explicitly rejected all 42). Nine of those 42 project one
exact clause each from verified WPT source; the other 33 are owned
render cases. Three separate unsupported-syntax checks verified that
native did not publish a partial frame and Chromium did not apply the rule.
No upstream scripts run and the derived cases are not full WPT passes.
Malformed expressions are distinct from successful native rendering:
the old and new CLI reject them explicitly, Chromium ignores those rules.

    zig build test-media-ranges -Dchromium=/path/to/chrome-headless-shell \
      -Dwpt-git=/path/to/pinned/wpt -Dwpt-source=/path/to/pinned/wpt/source \
      -Dstyled-baseline=/path/to/v21/zig-styled-browser \
      -Dstyled-candidate=/path/to/v22/zig-styled-browser

The native intake audit, unchanged upstream HTML/CSS/JS regression
profile and sealed wide CSS reftest shards are independent of these
owned/projected media cases. No live pages or exploit fixtures were used.

## Wide CSS inventory

Two additional whole shards (14 and 15) ran 278 distinct exact pinned
leaf reftests: seven matched the expected relationship in both
engines and 271 remained unsupported in Zig. The archived cumulative
2,398 of 4,716 eligible pairs combine new and earlier shard runs;
it is not a single fresh full-corpus run or a compliance percentage.
