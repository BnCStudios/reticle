# Zig headless browser: checkpoint 15

## CSS conditional declarations and computed custom properties

The Zig engine now checks bounded component-value syntax for CSS
`@supports` declarations containing `var()`, separately from the
computed-value grammar. A known property can pass its conditional
test before substitution even when a concrete value for that property
would be invalid. Unknown properties, malformed variable arguments and
duplicate declaration priorities are not accepted by this scanner.
Computed CSS-wide keywords in custom-property fallbacks now use the
receiving property's value from the parent for `inherit` and `unset`, or
the guaranteed-invalid initial value for `initial`.

All 148 opaque named colors are now recognized in the production Zig
cascade. See the [named-color evidence](../zig-browser-compliance-v5/standards/NAMED_COLORS_V15.md):
296/296 derived, two-spelling RGB probes match, up from 32/296.
These probes are not WPT passes and are not added to the reftest score.

## Verification scope

The full eligible static CSS variables category went **50 → 88/128**
with no lost passes. The earlier named-color-only step reached 73;
this checkpoint adds 15 more exact matches. All 38 gains were freshly
replayed against the pinned Chromium executable, which matches all
128 upstream relationships. Of the 40 not matched by Zig, 38 are
unsupported and two differ: `variable-supports-18.html` and
`variable-supports-50.html` (CDO / HTML comment-opening token handling).

On the exact wider CSS shard, passes increased from **3 to 5 of 157**;
152 are still unsupported. The HTML tree comparison stayed at
**1,107/1,109** against Chromium, with 1,107/1,109 against upstream
and the known reference split tracked separately. The frozen primitive
Test262 adapter stayed **330/399**. The full upstream-profile delta
found no regressions, and the extended profile completed with its
existing incomplete scope.

- The targeted CSS score uses the exact same 128 pinned, safely executable
  static WPT variable/reference pairs. Chromium and Zig are compared to
  each test's required reference-image relationship within each engine;
  this is not pixel-for-pixel comparison between different rasterizers.
- The previous native results and pinned Chromium evidence were held
  fixed as the targeted baseline. Every new paired pass was retested
  in both engines. Blob hashes and prior cases were retained.
- HTML and JavaScript were checked but unchanged. The existing adapters
  still have 864 excluded HTML fixture records and 53,433 standalone
  Test262 cases outside the bounded JS adapter. The full WPT runner was
  not run. Production gained no dependencies.
- CSS values containing multiple substituted tokens, CSS Syntax error
  recovery, full conditional grammar, contextual colors, and broader
  layout are still incomplete. Two separately authored malformed
  conditional rules expose different tokenizer/recovery behavior.
  The [controls](../zig-browser-compliance-v5/standards/css-conditional-controls-v15.json)
  show those failures rather than counting them as resolved.

## Reproduce

The pins and prerequisites are in [UPSTREAM_V12.md](UPSTREAM_V12.md).
Run `zig build test-extended` and `zig build test-upstream` from this
directory with the pinned local Chromium, WPT Git metadata and extracted
source, standalone Test262, and test-only SVG rasterizer. To check
regressions, use a separate immutable directory with copies of the
checkpoint-14 HTML, CSS and JS reports named `wide_{html,css,js}_report.json`
as `-Dupstream-baseline`. CSS shard 0/32 uses the same exact enrollment.

For the complete variable-category comparison, build the ReleaseSafe
`zig-styled-browser` binary. Run
`../zig-browser-compliance-v5/standards/named_color_wpt_replay_v15.py`
against `css-variable-category-after-v14.json` with the same source pins.
The driver verifies the baseline hash and the installed executable's
snapshot CLI and freshly rechecks recovered cases in Chromium. The
separate `css_conditional_controls_v15.py` driver returns a nonzero
status while a probe disagrees, and retains a report.
