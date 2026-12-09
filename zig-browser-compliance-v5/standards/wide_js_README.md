# Test262 full inventory and closed primitive adapter

The denominator is every `test/**/*.js` entry in
[tc39/test262 at 169bb1606b2fa39589677883e833eb5ebf210cd9](https://github.com/tc39/test262/tree/169bb1606b2fa39589677883e833eb5ebf210cd9).
The [upstream interpreting guide](https://github.com/tc39/test262/blob/169bb1606b2fa39589677883e833eb5ebf210cd9/INTERPRETING.md)
distinguishes standalone files, `_FIXTURE` support files and Test262 variants.
This adapter runs one normally non-strict script evaluation per eligible file;
it does not assert official harness coverage or run separate strict variants.

| Pinned inventory | Count |
| --- | ---: |
| JavaScript paths, all verified local blobs | 54,126 |
| Support files, not standalone tests | 294 |
| Standalone files | 53,832 |
| Outside this executable adapter | 53,433 |
| Eligible and run in both engines | 399 |
| Chromium matched the projected outcome | 399 |
| Zig matched the projected outcome | 85 |
| Zig reported an unsupported operation, syntax or limits | 295 |
| Zig mismatch | 19 |
| Eligible but not run | 0 |

The catalog retains the original path and git blob hash, every file's
disposition and, for eligible files, the exact byte SHA-256 and observed
outcomes. Unsupported grammar, mode, metadata, harness dependencies and
missing sources are excluded visibly; none count as passes. This is a
systematic all-path inventory with one safe executable projection, not
399 claimed official Test262 conformance results. Parse cases check the
adapter-visible error class, not precise rejection offsets.

## Reproduce

Fetch the immutable public commit into a dedicated Git object store. The
tests remain in the public Git object store; do not copy that repository
into a source bundle. The report bundles only this adapter, catalog and
outcomes; fixture provenance remains upstream. Test262's BSD license is
at that commit and already bundled in `fixture/test262/LICENSE`.

    git init /absolute/path/test262-source
    git -C /absolute/path/test262-source fetch --depth=1 https://github.com/tc39/test262.git 169bb1606b2fa39589677883e833eb5ebf210cd9

From this standards directory, install the existing Zig primitive assertion
harness and use pinned Chrome for Testing 158.0.8127.107:

    zig build -Doptimize=ReleaseSafe -j2
    python3 -B -m unittest wide_js_test
    python3 -B wide_js.py --repo /absolute/path/test262-source \
      --harness zig-out/bin/zig-test262-subset \
      --chromium /absolute/path/chrome-headless-shell \
      --output wide_js_report.json --inventory wide_js_inventory.jsonl.gz

Only fixtures accepted in their entirety by a bounded token and syntax
recognizer execute. The recognizer does not permit dynamic code, arbitrary
property access, loops, user-defined calls, nonprimitive objects, imports,
or host/network APIs. It permits literal expressions with local bindings,
sameValue assertions, and direct calls to a short reference list of pure
primitive numeric/string operations. Chromium is launched on a local
generated fixture/realm harness in its normal sandbox. The JavaScript
fixture sources themselves are supplied unchanged. Native Zig evaluates
with the existing primitive-only Test262 assertion host and fixed VM limits.

Use `--shards K --shard I` (zero-based) with separate output paths; a shard
keeps every path in inventory and labels paths owned by other shards.
A complete unsharded run can be reproduced with the command above.
`--strict` returns nonzero unless every standalone file matches in both
engines. Without the engine arguments the catalog can still be inspected;
eligible outcomes are labeled not run.
