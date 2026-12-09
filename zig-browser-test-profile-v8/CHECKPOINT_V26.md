# Checkpoint 26: keyframe definitions, strict paint, and the next Bootstrap gate

The native CSS intake now structurally parses `@keyframes` definitions.
It handles simple quoted and custom-identifier names, from/to and
percentage selectors, duplicate offsets, and recovery of an invalid
selector block without losing valid neighbors. The parser retains raw
declarations and source order for future playback and exposes neighboring
authored offsets; it does not claim to interpolate properties or synthesize
endpoints. See [CSS Animations Level 1, §3](https://www.w3.org/TR/css-animations-1/#keyframes).
Valid-but-unimplemented offset grammar and escapes remain explicit limits.

A definition alone cannot animate a box. In the current static profile,
inert definitions leave the underlying native paint unchanged; active
animation declarations still explicitly reject the snapshot. This is not
a blanket skip rule for animation. The two separate shorthand and linear
timing modules are tested groundwork and are not wired to production
paint. Do not count their tests as animation playback.

The CSS cascade now scans real rule boundaries and does not confuse a
quoted or nested delimiter with the end of its surrounding rule. The
scanner does not imply support for every selector, token, or declaration.
No new production dependency.

## The actual Bootstrap gate

The exact original frozen scripts-off fixture still requests the two
original stylesheets at their unchanged logical paths and verifies the
authored integrity hash. The engine gets past all five `@keyframes`
definitions and now returns `DeclarationLimit` before publishing a frame.
No screenshot is presented.

The primary sheet's first qualified rule has **117 custom declarations**.
The current rule limit is eight. The dedicated exact-rule projection
verified the 117 declarations and inherited use of `--bs-blue` in pinned
Chromium, and the Zig limit in isolation. A separate structural census
found 2,553 raw ordinary rules, 94 over the declaration cap, and 449
distinct custom-property names. These are source counts, not verified
selector matches. The [sanitized landmark evidence](../zig-browser-compliance-v5/standards/keyframes-v26/bootstrap-landmarks.md)
identifies the responsive layout, table, and visible inline SVG still
needed for a genuine render.

## Tests

The Chromium differential has 21 controls: 16 matching inert paints
(15 newly admitted), two conservative malformed/unsupported controls,
and three active-animation fixtures that Chromium animates and Zig
refuses without a partial frame. The comparison includes all five exact
Bootstrap definitions and two pinned WPT definition projections. It
does not run the upstream WPT animation harness or claim animation
conformance.

The release build retained 34 loopback cases at a 1 MiB stack boundary,
12 paired linked integrity application checks, and CSS intake and
cascade tests with freestanding boundary objects. Use the test profile
with the exact pinned Bootstrap CSS (third-party raw bytes are not
included here):

    zig build test-keyframes -Dchromium=/path/to/pinned/chrome-headless-shell \
      -Dstyled-candidate=/path/to/zig-styled-browser \
      -Dbootstrap-css=/path/to/frozen/bootstrap.min.css \
      -Dwpt-git=/path/to/pinned/wpt-git -Dwpt-source=/path/to/pinned/wpt-source

The larger architectural choice is written out in
[the Move 37 analysis](../zig-browser-compliance-v5/standards/keyframes-v26/MOVE37_CASCADE.md).
It was not implemented as part of this checkpoint.

Standalone prototype results: four ReleaseSafe shorthand tests and six
ReleaseSafe timing tests passed. The timing oracle compares observations
in pinned Chromium against explicit spec/unit-test expectations; 23 of
24 agree within 1e-9. The sole semantic disagreement is documented for
the zero-duration, infinite, alternate-reverse after-fill case. This
does not exercise engine paint or authorize a partial Bootstrap frame.

## Broad exact-source regression

The final native binary reran all **4,716** static CSS pairs admitted
by the frozen adapter. There were archived Chromium attempts for 3,258,
including one reference timeout. The 99 older paired passes were all
retained; 23 pairs where Chromium met the upstream relationship still
differed in Zig. The remaining 1,458 have no Chromium attempt in this
cohort. The native run still reports 4,542 explicitly unsupported pairs.
The count encountering `UnsupportedAtRule` dropped from 59 in checkpoint
23 to 23, while deeper unsupported CSS still prevents more full paired
passes. These figures are not a web-wide compliance score.
