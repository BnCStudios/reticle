# Checkpoint 13: ECMAScript primitive numeric intrinsics

This changes the **native Zig VM**, not the upstream tests or adapter.
ReleaseSafe Zig 0.17.1 and pinned Chromium 158.0.8127.107 ran the same
399 exact eligible files at Test262 commit
`169bb1606b2fa39589677883e833eb5ebf210cd9`. The 53,433 standalone
files outside the adapter were not executed. This is not overall
ECMAScript compliance or execution of all Test262 modes.

| Result | Before | After |
|---|---:|---:|
| Chromium matches expected result | 399 | 399 |
| Zig matches Chromium and expected result | 85 | 265 |
| Zig engine gaps on eligible tests | 295 | 134 |
| Other Zig mismatches | 19 | 0 |
| Eligible executions not run | 0 | 0 |

All 85 prior matches stayed matched; 161 engine gaps and 19 other
mismatches now match. `wide_js_comparison_v13.json` lists each changed
path and validates that its original byte hash, upstream expectation
and Chromium disposition were unchanged. Full observations are in
`wide_js_report_v13.json`.

Implemented pure callable primitive `Math` operations and `Object.is`,
primitive `Number`, `String` and `Boolean` calls, numeric constants and
coercing and non-coercing numeric predicates, and bounded `parseInt`
and `parseFloat` (including `Number` aliases). The implementation
distinguishes primitive conversions, complete numeric grammars and
longest-prefix parses, and handles ECMAScript whitespace and signed
zero. `parseInt` accumulates bounded integer limbs and rounds to
binary64 once. Ordinary lexical bindings still shadow the intrinsics.
References: [ToNumber](https://tc39.es/ecma262/multipage/abstract-operations.html#sec-tonumber),
[parseInt](https://tc39.es/ecma262/multipage/global-object.html#sec-parseint-string-radix),
and [Math numeric operations](https://tc39.es/ecma262/multipage/numbers-and-dates.html#sec-math-object).

This bounded VM does not yet model first-class function and object
values, object coercion, JavaScript constructor calls, or all number
formatting corner cases. Broader unary/operator coercion, exponentiation
syntax, `var`, and BigInt remain gaps. No new runtime dependency.

Verification: 13 Zig unit tests, 10 native CLI tests, aarch64
freestanding object build, curated Test262 unchanged at 40 passes and
one unsupported fixture, 192/192 pinned Chromium radix differential.
