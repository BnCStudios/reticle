# v83: first-class String methods and observable coercion

The pure Zig runtime now exposes the supported String prototype methods as actual callable values with stable identity, native name and length descriptors, distinct trim aliases, and branded not-a-constructor errors. Extracted, directly called, borrowed, and `Reflect.apply` calls use the same algorithms. Borrowed generic methods convert receivers and parameters in ECMAScript order across inherited accessors, ordinary converters, boxed strings and primitive inputs; `toString` and `valueOf` remain String-brand-checked. UTF-16 inputs, abrupt completion, and bounded storage/work remain distinct from successful coercion.

This checkpoint covers **229 newly verified exact Test262 originals across 27 String method directories**, rather than 229 authored fixtures. Under pinned Git revision 169bb1606b2fa39589677883e833eb5ebf210cd9 and stock Chromium Headless Shell 158.0.8127.107, all 458 required modes matched browser assertions. The exact v82 native source matched zero modes in this delta bundle. `reviewed.txt` is the reviewed, explicitly narrowed delta set; it is not a measure of the whole 1,073-path String prototype inventory. **7,360/53,832 (13.67%)** verified originals after retention, from 7,131.

| Independent gate | Result |
|---|---:|
| Fresh unchanged Test262 originals | 229/229 |
| Fresh exact original native/Chromium modes | 458/458 |
| Archived original raw mode differential | 14,127/14,127 unchanged |
| Authored native public CLI vs Chromium | 36/36 modes |
| ReleaseSafe VM | 168/168 |
| Public stdin CLI tests | 16/16 |

Raw retention checks previous IDs but do not freshly re-score their historical per-cohort harnesses; 439 raw modes require such context. Native descriptor-helper checks still exercise real heap access/write/delete paths and must agree with the stock Test262 helper's assertion count. The official count excludes authored probes, unknown cases, unscoped methods, and unsupported Symbols/RegExp protocols, including regex overloads of `split` and `replace`. The browser-oracle exposes no hosted APIs to the pure Zig runtime.

To reproduce, prepare two physical JS core module sources as `baseline/src` and `candidate/src` in a writable replay directory with these scripts, copy the previous `release-js-v82.json.gz` to `prior.json.gz`, and supply the workspace containing the existing pinned Test262 Git objects, toolchain, and Chromium binary:

```sh
bash build.sh "$WORKSPACE"
python3 replay.py "$WORKSPACE"
python3 retention.py "$WORKSPACE"
python3 seal.py
python3 authored.py "$WORKSPACE" "$NATIVE_EVAL" authored-replay.json
```

The sealed proof digest refers to the uncompressed JSON. `frontier.json.gz` and `frontier-probes.json` are separate next-step diagnostics, not progress credit. The latter found five concrete two-mode gaps in Math/Number/Boolean first-class callables, Array method descriptors, and generic Array length/index coercion; the other four paired authored controls already agree.
