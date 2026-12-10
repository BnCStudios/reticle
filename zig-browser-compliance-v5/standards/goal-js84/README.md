# v84: native descriptors across Math, Array, Number, and Boolean

This builds on the v83 callable and coercion work. Supported Math, Array, Number and Boolean methods now have stable callable identity and live own `name` and `length` descriptors. Borrowed calls and `Reflect.apply` route to the same algorithms as direct calls. Numeric and Boolean prototype operations are brand-checked, and these native methods reject construction with actual TypeError. Math constant descriptors are nonwritable and nonconfigurable. Math method and constant own names have the pinned Chromium order. `Math.random` exposes its callable shape without granting this deterministic VM an entropy source; executing it remains unsupported.

Supported generic Array operations now read `length` once, coerce it using actual ordinary methods or accessors, clamp it before the local storage/index bounds, and coerce their remaining integer parameters in order. Sparse own/inherited elements and boxed String UTF-16 indices remain distinct. Generic mutations, Array species, full wrapper prototype mutation, Symbol properties, and whole-browser behavior are not implied.

| Fresh exact Test262 originals | Newly verified |
|---|---:|
| Array methods | 222 |
| Math | 158 |
| Number prototype | 19 |
| Boolean prototype | 14 |
| Total | **413** |

All **826 required modes** of newly counted unchanged originals matched pinned Chromium; v83 native matched zero in this delta set. Overall **7,773/53,832 (14.44%)** verified originals, up from 7,360. The newly credited cohort is a reviewed delta set, not a measure of all admitted family paths. All **14,585** prior raw native mode observations were unchanged, including 14,094 raw successes; 491 modes depend on their prior scoring harness/profile. This does not freshly re-score the historical per-cohort harnesses. Public CLI differential: **40/40** authored modes (no official credit). ReleaseSafe VM **171/171** and public CLI **16/16**.

The read-only discovery script inventories already implemented method families. Inspect `reviewed.txt` for the exact approved paths. Descriptors claimed here are checked against real stock Test262 helper assertions in Chromium and native descriptor accesses/probes; the runner compares assertion counts as well as terminal dispositions. Cases requiring arbitrary eval, timers, network, unsupported features, or unreviewed scripts are not included.

Reproduction in a writable scratch folder with physical exact source trees at `baseline/src` and `candidate/src`, prior pinned ledger copied to `prior.json.gz`, and installed pinned Chromium and Zig in the workspace:

```sh
bash build.sh "$WORKSPACE"
python3 replay.py "$WORKSPACE"
python3 retention.py "$WORKSPACE"
python3 seal.py
python3 authored.py "$WORKSPACE" "$NATIVE_EVAL" authored-replay.json
```

The replay ledger references the uncompressed proof digest. ReleaseSafe tooling uses `-fstrip` to avoid a debug emitter failure unrelated to product behavior. A separate experimental AArch64 freestanding build was killed by the environment, so this checkpoint does not claim that verification.
