# Zig browser checkpoint 41: JavaScript exceptions, string units, and the push toward 10% Test262

The goal is **5,384 independently verified passing files** out of the same 53,832 standalone Test262 files. The denominator does not include 294 support fixtures, generated mode copies, vendored duplicates, or authored controls.

## Engine changes

- **Exceptions:** Real throw, try/catch/finally, optional and scoped catches, propagation across direct named calls, and finally completion override now execute in Zig. Caught primitive throws behave as tested; an uncaught throw rolls back the uncommitted VM transaction. Engine resource limits, host denials, and other unsupported runtime errors are not converted into catchable JS exception values. Generic exception objects and destructuring catch patterns remain outside this lane. Twenty exact files matched Chromium in 39 required mode runs; 13 authored controls remain separate.
- **String values:** Added real charAt, charCodeAt, codePointAt, relative at, concat, primitive repeat, valueOf and trim aliases. Numeric indexing reads JS UTF-16 units, including the two units of an astral character, without changing UTF-8 host storage. A one-unit result that would be an isolated surrogate is still not representable as a host string; failures remain recorded, not substituted. The string family census inventoried all 127 files, admitted 12 and verified 10; the remaining two admitted cases fail on isolated-surrogate literals. See [ECMAScript text processing](https://tc39.es/ecma262/multipage/text-processing.html) for the actual indexing contract.
- **Exact pin migration:** 117 additional standalone files independently matched both engines in all 234 required mode pairs. Their upstream paths and exact Git bytes were checked against the previously reviewed vendored fixtures and the standalone pin. Previously counted IDs are excluded, including four overlapping coalescing cases. This verifies already implemented behavior on the correct standalone denominator; it does not assert 117 new engine features.
- **Wider admission:** The whole-file recognizer measures bounded numeric, Boolean, BigInt, String, update, selected loop, and direct-function source rather than applying rules by filename. It inventories the full pinned tree, enrolls only reviewed grammar and mode/expectation combinations, and requires every needed mode to match Zig and Chromium for file credit. Out-of-scope failures and reference disagreements remain visible. Reference compile-context disagreements are not counted as passes merely because a parse error looks plausible.

CSS and HTML retain the v40 verified snapshots; this checkpoint focuses on JavaScript and does not claim new passes for either suite. No production dependency was added. The standalone source archive includes the native Zig engine, exact fixture artifacts, reports, and a reproducible deduplicating scoreboard.

## Next high-leverage implementation

Build real ordinary objects, sparse arrays, and function values/callbacks on the same transactional allocator, then add descriptors and prototype semantics. Large exact corpus groups depend on these together; enumerating more isolated primitive assertions alone won't reach 10%. The pinned inventory and the implementation order are in ROADMAP_TO_10.md.

## Verified total

**838/53,832 = 1.557%**, up **405** since checkpoint 40. **4,546** more to 10%. Each lane has overlapping and new IDs listed in the source-verified ledger.

- frozen: 399 passing in that lane, 399 newly contributed to this deduplicated union.
- functions: 34 passing in that lane, 34 newly contributed to this deduplicated union.
- exceptions: 20 passing in that lane, 20 newly contributed to this deduplicated union.
- exact pin migration: 117 passing in that lane, 117 newly contributed to this deduplicated union.
- UTF-16 string units: 10 passing in that lane, 10 newly contributed to this deduplicated union.
- expanded closed runner: 722 passing in that lane, 258 newly contributed to this deduplicated union.

This is a verified lower bound, not the pass rate of all unrun or rejected files. CSS remains 138/40,514 (0.341%) across v40 profiles, and primary HTML parsing remains 1,105/1,973 (56.01%) in the last measured v40 run. These non-JavaScript suites were not rerun for this checkpoint.
