# Checkpoint 44: 4.52% of the pinned Test262 inventory

**2,434 of 53,832 verified standalone files (4.5215%), up 923 from 1,511.**
The 4% threshold was 2,154 files; the result is 280 above it. The fixed
denominator excludes 294 support files and still includes tests outside
the executable profile. This is a JavaScript result, not a system-wide
HTML/CSS/JS parity percentage. HTML and CSS scores were not recomputed.

| Newly exercised feature group | Exact files passing every required mode | Distinct new IDs |
| --- | ---: | ---: |
| Boxed primitives and ordinary Object conversion | 483 / 489 | 483 |
| Array callbacks | 361 / 391 | 361 |
| Legacy control flow | 30 / 30 | 30 |
| Lossless UTF-16 and String operations | 26 / 27 | 26 |
| Array comparison fixtures | 16 / 19 | 16 |
| Modern control flow | 8 / 8 | 7 |

Upstream bodies ran unchanged. Native and Chromium must agree in every
metadata-required classic script mode. Original Git blob and SHA-256,
exact assertion/phase behavior, and all modes are checked. Authored
controls remain separate and add zero to the score. 2,977 native
mode reruns on the final build reconfirmed every one of the 1,511
prior verified files against the frozen paired Chromium observations.

Test262 pin: `169bb1606b2fa39589677883e833eb5ebf210cd9`. Chromium
Headless Shell 158.0.8127.107, SHA-256
`b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`.
ReleaseSafe standards executable SHA-256
`9bb920d2d1f0d9a879289bef002e61cfd734500c36ad17de0bd4488059cf214d`.
All exact reports, byte seals, controls, and the union verifier are in
`zig-browser-compliance-v5/standards/goal-v44/`.

## What the engine now does

- Function expressions and arrows have genuine identity and lexical
  capture within the same script transaction. Native array methods call
  them for `map`, `filter`, `reduce`, `reduceRight`, `forEach`,
  `every`, `some`, and the `find` family. Tested behavior includes
  shared mutable captures, per-iteration bindings, actual callback
  arguments, sparse slots, length snapshots, and mid-traversal mutation.
- Boxed Number, Boolean and String now retain primitive value and object
  identity separately. In the supported own-data scope, the engine does
  real coercion, wrapper inspection, String index reads, constructor/type
  checks, and preserves existing objects through `Object(value)`.
- A valid JavaScript string can contain an isolated UTF-16 surrogate;
  the engine preserves it across equality and indexing. It also supports
  `fromCharCode`, `fromCodePoint`, padding and well-formedness methods.
  Ordinary host calls and JSON output do not expose invalid UTF-8 or
  executable heap handles. The isolated standards executable alone
  receives bounded equality verdicts without access to JS heap objects.

Primary specifications: [indexed collections](https://tc39.es/ecma262/multipage/indexed-collections.html#sec-array-objects),
[fundamental objects](https://tc39.es/ecma262/multipage/fundamental-objects.html),
and [the String type](https://tc39.es/ecma262/multipage/ecmascript-data-types-and-values.html#sec-ecmascript-language-types-string-type).

## Next gaps

**2,950 more to 10%; 24,482 more to 50%.** The next high-yield work is
real descriptors and prototype lookup, plus boxing an explicit primitive
callback receiver in sloppy mode. The current closure store is
transaction-scoped, so later scripts cannot invoke closures backed by
older source. General accessors, arbitrary prototype mutation,
and cross-realm behavior are not part of this claim.

## Release gate

ReleaseSafe passed 89 Zig tests, 16 public CLI tests, and the AArch64
freestanding audit. The actual styled browser passed 13 native tests,
37 HTTP/CLI integration tests, and 3 loopback journeys. A new loopback
fixture exercised callbacks, sparse reduction, boxed numeric coercion
and a String constructor in one click; the agent action changed from
“Calculate total” to “Total: 8” in the same revision as the rendered frame.
