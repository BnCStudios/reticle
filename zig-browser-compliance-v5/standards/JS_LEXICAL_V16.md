# JavaScript lexical grammar and update expressions, checkpoint 16

The bounded Zig core now recognizes ECMAScript whitespace and line
terminators between tokens, in comments, and when selecting the legal
postfix or next-statement prefix interpretation. Bracket-free grouped
prefix names can be updated as references rather than evaluated as values.
A reserved word cannot be declared as a binding; `debugger` is a legal
no-op statement when no debugger is attached.

For classic scripts, Annex B octal integer literals and non-octal decimal
integers use the appropriate exact conversion path. A separator attached
to the leading-zero form is a syntax error. Annex B legacy string escapes
preserve the standard octal digit limits and non-octal escape behavior.
Fixed hex and Unicode escapes flag malformed syntax; code-point and
identity escapes are also supported. The exact script directive prologue
disables legacy numeric and escape forms in strict code. This is not a
claim of full strict mode, UTF-16 lone-surrogate storage, Unicode
identifiers, or general ASI beyond the admitted statement grammar.

The VM can report parse, setup, and runtime phases independently of the
error's name. The existing 399-case adapter retains its frozen non-strict
enrollment and error policy. A separate mode-aware adapter can apply this
diagnostic without mixing the results or awarding a match for unsupported
grammar returned before the expected phase.

## Verified results

The exact frozen 399-case native score moved **330 → 384/399** with
54 recoveries and no regressions. Chromium passed all 399 with unchanged
observations. All 15 remaining enrolled gaps are BigInt literals or
arithmetic. 53,433 standalone upstream tests remain outside this
non-strict adapter. The 20 separately authored Chromium controls
all matched (including controls where strict-mode behavior must differ)
and are not added to the upstream denominator.

## Reproduce

With Zig 0.17.1, run `zig build audit -Doptimize=ReleaseSafe --summary all`
under `zig-browser-js-core-v4`. It executes the native parser/VM and CLI
tests and compiles the AArch64 freestanding boundary. Build the local
standards harness in this directory and run `wide_js.py` against the
pinned Test262 repository and Chromium 158.0.8127.107. Compare the
immutable checkpoint-15 and current result with `js_lexical_delta_v16.py`:
the gate checks case IDs, source hashes, expectations and unchanged
Chromium outcomes, and rejects any lost prior match. The authored
`chromium_lexical_v16.py` controls are independent and do not count
toward Test262 totals.

Spec: [ECMAScript lexical grammar](https://tc39.es/ecma262/multipage/ecmascript-language-lexical-grammar.html)
and [statements and declarations](https://tc39.es/ecma262/multipage/ecmascript-language-statements-and-declarations.html).
