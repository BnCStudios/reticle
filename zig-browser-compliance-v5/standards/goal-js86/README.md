# v86: exotic own properties, observed array mutations, and ordinary constructors

String wrappers now expose immutable UTF-16 code-unit properties and the non-enumerable length through one virtual own-descriptor/key model. Supplemental integer keys merge in numeric order before length and the named properties; compatible descriptor redefinitions leave immutable properties intact. Object key, descriptor, assignment, value/entry and descriptor-source enumeration use that model. Non-string scalar wrappers can skip heap allocation when no own keys exist.

Array length definition performs separately observable ToUint32 and ToNumber conversions. Array mutators with non-default index descriptors, inherited accessors, or argument side effects use ordinary Set and Delete behavior. Generic mutators preserve native operation order and the preceding writes or deletes when later JavaScript errors are caught. Direct plain-array inputs still use the existing fast path. Custom Array species, arbitrary Symbol keys, and unbounded data are not covered.

Normal functions can construct bounded ordinary objects with a live prototype, explicit object return override, and named-identifier instanceof. Reflect.construct validates the constructor before reading an array-like argument list, then reads the current new-target prototype. Ordinary function name, length and prototype descriptors are materialized on demand. Broader callable-object prototype semantics, legacy active-call caller/arguments reflection, arbitrary callable constructor/prototype values, and general ECMAScript syntax remain outside this proof.

**8,354/53,832 (15.52%)** verified original Test262 files, **+334**. New IDs by family: 312 Object, 21 Array, 1 JSON. In the reviewed cohort of 342 untouched originals, every newly counted file matched pinned Chromium in both required modes; the exact v85 native comparator passed zero of its 668 required modes. All 15,905 prior raw-mode diagnostics remained unchanged; 15,172 raw modes succeeded, and the rest require their historical wrappers. Raw retention is not a fresh run of all historical scoring harnesses.

The public Zig eval CLI matched Chromium on 40/40 authored observations; 177 ReleaseSafe VM and 16 CLI tests passed. Authored probes and native release tests are not counted in the Test262 total. No new runtime dependency.

Reproduction: prepare exact physical JS core source directories under baseline/src (v85) and candidate/src (v86), and put v85's release-js-v85.json.gz here as prior.json.gz. The original test source revision and Chromium hash are checked by the sibling runners; the reviewed original paths are listed verbatim in reviewed.txt. Run:

```sh
bash build.sh "$WORKSPACE"
python3 replay.py "$WORKSPACE"
python3 retention.py "$WORKSPACE"
python3 seal.py
python3 authored.py "$WORKSPACE" "$NATIVE_EVAL" authored-replay.json
```

The paired test proof is packed with gzip; the JSON digest recorded in the cumulative ledger refers to the uncompressed proof.
