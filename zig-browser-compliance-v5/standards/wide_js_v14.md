# Checkpoint 14: JS operator coercion, exponentiation, and script declarations

The same 399 exact eligible Test262 files at commit
`169bb1606b2fa39589677883e833eb5ebf210cd9` ran in ReleaseSafe Zig and
pinned Chromium 158.0.8127.107. Case paths, bytes, expectations,
the adapter, and all 399 Chromium outcomes were unchanged. **330
Zig matches, up from 265; 69 remaining engine gaps, down from 134.**
All 265 earlier matches stayed matched; zero other mismatches or
eligible cases unrun. The other 53,433 standalone files are still
outside this adapter; this is not a complete ECMAScript score.

Pure Zig implements primitive unary and arithmetic coercion, string
concatenation and UTF-16 code-unit ordering for the currently represented
strings, primitive abstract equality, Number bitwise operations and shifts,
and right-associative exponentiation. An unparenthesized unary base
of exponentiation rejects as a syntax error even in a skipped branch.
Named prefix/postfix updates coerce once and respect TDZ and immutability.
Script-level `var` bindings hoist through blocks, exist even if a branch
doesn't run, and do not reinitialize on an empty redeclaration. The
preflight catches conflicts with lexical bindings before execution.

The VM still does not support BigInt, first-class objects or functions,
legacy octal behavior and other Annex B features, ASI, or general member
updates. It does not model a browser global object or full ECMAScript
language/host semantics. Its UTF-8 storage still doesn't represent
standalone UTF-16 surrogate code units. No runtime dependencies added.

- `wide_js_report_v14.json` is the complete 399-case result.
- `wide_js_comparison_v14.json` records every changed case and both report hashes.
- `chromium_primitives_v14.py` / `chromium_primitives_v14.json`:
  29/29 authored, direct Chromium comparisons, including signed zero,
  update and hoisting rules, and invalid exponentiation grammar.
- The separate authored 100-case diagnostic retained all exact source
  and argument hashes. Only 11 obsolete deliberate gap expectations
  changed to supported outcomes: 81 passes, 19 gaps, no failures.
  That legacy diagnostic uses Node as a development oracle; it is
  not counted as Chromium evidence. The 11 exact promoted inputs
  are independently exercised by the pinned Chromium script.
- Native audit: 15 Zig tests, 10 stdin CLI tests, aarch64-freestanding
  object build. Existing curated Test262: 40 pass, 1 known gap;
  pinned Chromium radix differential 192/192.

Primary semantics:
[Unary operators](https://tc39.es/ecma262/multipage/ecmascript-language-expressions.html#sec-unary-operators),
[exponentiation](https://tc39.es/ecma262/multipage/ecmascript-language-expressions.html#sec-exp-operator),
[primitive abstract operations](https://tc39.es/ecma262/multipage/abstract-operations.html),
[variable statement](https://tc39.es/ecma262/multipage/ecmascript-language-statements-and-declarations.html#sec-variable-statement).
