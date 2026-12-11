# v221: overscroll CSSOM and exact Vercel replay coverage

The isolated native CSSOM supports one- and two-axis overscroll-behavior
values and four physical/logical longhands. Specified shorthand
coalesces equal values, and declaration updates preserve the order of
potentially competing physical/logical assignments. The computed-value
probe supports isolated declarations and refuses unresolved competing
axes. This does not implement native scroll chaining or browsing gestures.

All 71 operations in the three exact WPT parsing and computed fixtures
passed in Zig and in pinned Chromium with the unchanged test files.
CSS 2,960/40,514 (7.31%); JavaScript 9,319/53,832 (17.31%);
HTML tree 1,956/1,973 (99.14%). Two unrelated quotes fixtures disagree
with the pinned browser and receive no credit. The monitor uses the
unmodified WPT test bodies and standard testharness, appending passive
observation to the WPT reporter and CSS test helper only.

The ten-site harness accepts the existing authenticated Vercel
linked-font profile through explicit, SHA-pinned inputs. It does not
substitute a website or remove effects. The exact Vercel archive
clears the prior stylesheet at-rule refusal under this profile but the
renderer still refuses unsupported property admission; zero output.
Bootstrap Dashboard remains the only nonblank original scripts-off
first frame. No changed frozen input, user agent or native budget.

The render gate kept all 2,067 retained exact outcomes unchanged.
The verified linked archive has 13 authenticated offline font descriptors;
the inline failure is on the original embedded SVG mask’s mask-type
declaration, not on a missing stylesheet.
