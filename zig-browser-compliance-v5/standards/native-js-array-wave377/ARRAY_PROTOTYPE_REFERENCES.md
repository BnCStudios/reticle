# Array callbacks observe live intrinsic references

The existing bounded member-reference machinery now resolves unshadowed
`Array`, `Object` and `String` constructors when an assignment or deletion
traverses their existing prototype. The direct dot and exact quoted
prototype key resolve to the same source-owned object as the alias. Local
bindings and lexical functions keep precedence. Setter, deletion,
descriptor, and inherited lookup still use the normal VM paths.

Seven callback families were compared in the pinned Test262 tree at
`169bb1606b2fa39589677883e833eb5ebf210cd9`: `reduce`, `reduceRight`, `map`,
`filter`, `every`, `some`, and `forEach`. The recorded matrix distinguishes
95 original files newly fixed by this change from 452 files that already
passed the baseline. Required sloppy/strict variants are run unchanged;
the actual pinned browser runs the original Test262 assert and helper
scripts. File credit requires every enrolled mode, explicit assertion
execution, and Chromium agreement. No case was adapted to the engine.
The authored comparison demonstrates alias identity, ordinary shadowing,
live inherited holes and getter receiver identity without counting those
checks as suite files.

This does not change Object/Array/String constructor bindings, cross-realm
behavior, JavaScript globals, transport, or browser authority. Coverage of
Number/Boolean prototype mutation, callable array-like receivers, and
unsupported helpers is not inferred.
