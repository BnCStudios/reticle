# Pinned standards enrollment (separate from the 500-case matrix)

**Current JavaScript evidence:** [checkpoint 10](TEST262_V10.md) supersedes the historical seven-file results below.

## ECMAScript Test262: actual seven-file execution

Upstream: [TC39 Test262](https://github.com/tc39/test262/tree/169bb1606b2fa39589677883e833eb5ebf210cd9), pinned to the exact commit recorded in `test262_manifest.json`. Seven curated, unmodified source files and the original BSD license live under `fixture/test262`. Each file has its original upstream path and a SHA-256 lock. These are not generated lookalikes.

Run from this directory with the same Zig toolchain as the browser:

    zig build -Doptimize=ReleaseSafe -j2
    python3 -B run_test262.py --output test262_report.json
    python3 -B -m unittest -v test_runner.py

The restricted native harness binds only primitive `assert.sameValue`; it checks SameValue behavior for signed zero, NaN and type distinction before starting the exact-byte fixture runs. No Node engine, network, upstream runner install, or general host evaluation is involved. Each case uses a fresh process, bounded input, and a deadline. Hash verification covers every source before the first native execution. An unexpected change, including a stale gap that now passes, is a failure requiring review, not a hidden amendment to the baseline.

The result models one mode-neutral run per selected file (not the full Test262 strict/sloppy variants, harness, features, phases, or coverage). The one narrow runtime-negative TDZ file maps Zig `MissingBinding` to the declared `ReferenceError` for that specific scenario. Positive and known-gap rows are separate from each other and from the original 500 cases. No global JavaScript conformance or pass rate is inferred.

## WPT CSS: authentic pair enrolled, not run

[WPT CSS Cascade inheritance case](https://github.com/web-platform-tests/wpt/blob/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/css/css-cascade/all-prop-inherit-color.html) and its original `rel=match` green-text reference are pinned unchanged under `fixture/wpt`, beside the original BSD license. `python3 -B verify_wpt.py` verifies byte hashes and the relative reference relation without opening a browser, executing script, or requesting any resources. `wpt_enrollment.json` reports `not_run`: a real WPT reftest requires the test and reference rendered independently and compared at a common viewport by an enabled browser runner. This is not a WPT pass, and no color or geometry proxy is substituted.

## V7: paired Chromium verification of lexical fixes

The scoped native changes follow ECMA-262 [line terminators (§12.3)](https://tc39.es/ecma262/multipage/ecmascript-language-lexical-grammar.html#sec-line-terminators),
[string literals and their static string value (§12.9.4)](https://tc39.es/ecma262/multipage/ecmascript-language-lexical-grammar.html#sec-literals-string-literals),
and [numeric literals (§12.9.3)](https://tc39.es/ecma262/multipage/ecmascript-language-lexical-grammar.html#sec-literals-numeric-literals).
The VM treats escaped literal U+2028/U+2029 as zero-byte continuations, while
retaining the unescaped characters in string values. Decimal separators may
occur between digits within the integer, fractional, and exponent components;
this does not add non-decimal literals, BigInts, or legacy octal.

Test262's seven unchanged source files and BSD license remain pinned to
`169bb1606b2fa39589677883e833eb5ebf210cd9` with manifest SHA-256 validation.
Both original single/double-quote continuation files (five assertions each) and
the original decimal separator file (ten assertions) now pass the Zig harness:
six passes and one known gap. The remaining file uses a function callback in
`assert.throws`, outside the current Zig grammar.

`chromium_test262.py` independently evaluates the seven pinned original inputs
in fresh Chromium realms with only the relevant Test262 assertion behavior.
It also pairs 14 decimal boundary probes (including JS-L040) against the native
Zig CLI. Chrome for Testing 158.0.8127.107 matched all 7 upstream outcomes;
all 14 additional decimal probes matched, including invalid-placement rejections.
These mode-neutral lanes do not substitute for the official Test262 runner, and
the targeted probes do not change the existing 230-case Chromium gate.

    python3 -B chromium_test262.py --chromium /path/to/chrome-headless-shell \
      --expected-version 158.0.8127.107 --zig ../../zig-browser-js-core-v4/zig-out/bin/zig-js-core \
      --output chromium_test262_report.json
