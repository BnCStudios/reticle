# Checkpoint 52: nested block flow and wider CSSOM

CSS: **671 / 40,514 pinned WPT variants (1.6562%)**, previously 628 (1.5501%).
The new ledger adds 32 specified-value and 10 computed-value CSSOM fixtures:
column grammar, containment and intrinsic sizes, grid gaps and grid-auto-flow,
fragmentation counts, page names, and shape margin/threshold. One separate
background-clip reftest was already supported in v51 and is newly verified
on both snapshots. It is not a regression recovery or new layout behavior.

The static Zig browser now prepares nested block widths parent-first and
height contributions child-first. It uses real content-box widths for
percentage child dimensions and margins, resolving horizontal auto margins
after min/max and width selection. Parent padding and borders establish the
child origin and stop child margins from escaping. The same margin-collapse
state machine handles adjoining child margins, and later siblings see the
parent's real auto height. Six authored control pages matched pinned Chromium
pixel-for-pixel at 800×600. These controls are not included in the WPT count.

## Verification

- WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; Chrome for Testing Headless
  Shell 158.0.8127.107, SHA-256
  `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`.
- 211/211 previously credited native rendered variants retained against
  their archived pinned Chromium witnesses. 268/268 prior specified and
  128/128 computed CSSOM variants retained on the native probes. New CSSOM
  credits required whole-fixture results and freshly observed Chromium.
- From 2,287 relevant WPT candidates, 355 eligible original HTML pairs ran
  through the native preflight, and only one pair admitted both documents.
  Unsupported and unrun variants are not credited. Different or unsupported
  MIME and additional CSS/markup gaps are recorded separately.
- 121 native ReleaseSafe cascade, 26 layout, and 103 CSS intake unit tests
  passed, plus 10 intake CLI cases and a freestanding AArch64 layout build.
  The dedicated CSSOM probes and tests passed independently.
- JavaScript stays at **5,384 / 53,832 (10.0015%)** under the no-harness
  Test262 ledger. No JS source changes or new replay in this checkpoint.
  The JavaScript score remains separate from browser Web API coverage.

## Evidence and scope

See [the CSS score ledger](../zig-browser-compliance-v5/standards/goal-css52/release-css-progress.json),
[CSSOM scope](../zig-browser-compliance-v5/standards/goal-css52/CSSOM_SCOPE.md),
and [native layout comparisons](../zig-browser-compliance-v5/standards/goal-css52/layout-exact.json).

The scope is normal flow and bounded geometry, not floats, full nested margin
escape, mixed inline and block formatting, fractional horizontal placement,
or CSSOM-backed multicolumn paint. Refusals keep the previous frame rather than
presenting a guessed result. The next milestone should combine richer inline
and mixed block formatting with earlier stylesheet/HTML admission so more
original WPT pairs reach the renderer. The implementation uses only Zig; the
reference browser and rasterizer are test tools.
