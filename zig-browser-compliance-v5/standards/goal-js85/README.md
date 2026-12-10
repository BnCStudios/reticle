# v85: static callable descriptors and generic Array mutation

Existing Object, Array, Number, String, JSON, and four global numeric routines now share first-class native callable dispatch and live name/length descriptors. Built-in static methods keep stable identity, work when detached or borrowed, and reject construction with a real TypeError after argument evaluation. Number parser names share identity with their global aliases. Object and Array constructor own string keys match the pinned Chromium order. This includes the visible shapes of `Object.getOwnPropertySymbols` and `Array.fromAsync`; their execution still refuses because Symbol keys and asynchronous iteration are not admitted. Arbitrary constructors used by `Array.from` or `Array.of` are still outside the bounded path.

Array methods `push`, `pop`, `shift`, `unshift`, `reverse`, `fill`, `copyWithin`, `splice`, and `sort` can now operate on ordinary array-like receivers. Ordinary setters, sparse/inherited properties, and throwing writes or deletions use existing descriptor operations in language order. The implementation keeps already-completed JS writes if a script catches a later language error. The existing plain-array fast path and its work accounting remain separate. Custom Array species, a general Symbol model, proxies, RegExp, and async semantics are outside scope.

| Newly verified original Test262 tests | Count |
|---|---:|
| Object | 153 |
| Array | 53 |
| Number | 14 |
| String | 8 |
| JSON | 8 |
| Global numeric functions | 11 |
| Total | **247** |

**494/494** required modes match pinned Chromium against unchanged, hash-tracked Test262 input bytes. The exact v84 native comparator matched zero modes in this delta set. The reviewed delta is not a full test-family score. Overall **8,020/53,832 (14.90%)** verified originals, up from 7,773. All **15,411** prior native raw-mode observations were unchanged, including 14,766 raw successes; 645 raw modes depend on prior scoring context. The public eval CLI matched Chromium on **40/40** authored paired modes; all **174** ReleaseSafe VM tests and **16** CLI tests passed. Authored probes and release tests do not count toward Test262.

To reproduce, prepare physical exact JS core source directories at `baseline/src` and `candidate/src` in a writable replay folder. Copy v84's `release-js-v84.json.gz` to `prior.json.gz`. The workspace supplies the installed pinned Test262 Git objects, Chromium oracle, and pure Zig toolchain. The exact allowed source paths are in `reviewed.txt`.

```sh
bash build.sh "$WORKSPACE"
python3 replay.py "$WORKSPACE"
python3 retention.py "$WORKSPACE"
python3 seal.py
python3 authored.py "$WORKSPACE" "$NATIVE_EVAL" authored-replay.json
```

The pin ledger's proof digest refers to the uncompressed JSON. Raw retention is a differential of exact previous IDs and modes, not a fresh re-score of all historical harness configurations.
