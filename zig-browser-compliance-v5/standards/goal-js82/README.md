# v82 native JavaScript: sequence expressions and own-property checks

The pure Zig interpreter now evaluates comma sequences left to right in expression contexts and returns the final value, not its receiver reference. This covers grouping, statement expressions, condition/update expressions, switch clauses, return/throw, and member subscripts. Array, declaration, parameter and argument commas retain their separate grammar. The new path honors short-circuit, abrupt termination, and existing work bounds.

Own-property queries now share the same descriptor read for ordinary objects, sparse arrays, and primitive string wrappers. They see Array length as non-enumerable, count UTF-16 string indices as own enumerable properties, ignore inherited slots, and do not invoke getters. `Object.hasOwn` rejects a nullish receiver before coercing its key, while the prototype methods coerce the key first. Unsupported callable descriptors still refuse rather than pretend the property is absent.

| Evidence | v81 | v82 |
|---|---:|---:|
| Reviewed unchanged Test262 originals, both modes | 0/7 | 5/7 |
| Verified IDs / pinned standalone population | 7,126/53,832 | 7,131/53,832 (13.25%) |

The pinned Chromium Headless Shell passed all 14 required modes; Zig matched 10. Two reviewed originals still require a catchable unresolvable reference. The VM intentionally retains its `MissingBinding` diagnostic for those, not a JavaScript `ReferenceError` completion. Direct `eval`, proper tail calls, Symbols, and full callable shape support were not in scope.

The archived 7,126 IDs were retained, and all 14,117 direct raw-mode comparisons agreed. The raw ledger check is not a re-score of every historical test harness; 439 raw modes still require their historical wrappers. The public CLI passed its 16 tests, and the VM passed 166 ReleaseSafe tests. Separate authored public-CLI comparison: 26/28 modes exactly matched Chromium, and two malformed object-literal modes were refused as `UnsupportedSyntax` rather than classified as `InvalidSyntax`. No authored probes add official credit.

To reproduce, copy the scripts to a writable work folder with two physical JS-core source trees at `baseline/src` and `candidate/src`. Copy v81's `release-js-v81.json.gz` into the folder as `prior.json.gz`. With the local pinned Zig toolchain, Test262 Git objects and Chromium fixtures available, run:

```sh
bash build.sh "$WORKSPACE"
python3 replay.py "$WORKSPACE"
python3 retention.py "$WORKSPACE"
python3 seal.py
python3 authored.py "$WORKSPACE" "$NATIVE_EVAL" authored-replay.json
```
