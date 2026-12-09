# Direct function compatibility: additional same-pin inventory

This curated gate uses 34 original Test262 files at
169bb1606b2fa39589677883e833eb5ebf210cd9, the exact same commit as the
separate frozen 399-case adapter. The checked manifest lists every original
path, Git object ID, SHA-256 and requested mode. The runner verifies the
files and license, checks disjointness from all 399 baseline IDs, and
executes each original file in both the native and pinned Chromium engines.
For fixtures marked onlyStrict, both harnesses prepend the same strict
prologue. Native parse phase is checked directly for syntax negatives.

There are 10 positive files (19 upstream assertions total) and 24 parse
negatives. Twelve original controls are separate and can never increase
the upstream file count. Scenarios include direct-call hoisting, lexical
rather than caller name lookup, default parameter initialization order and
TDZ, recursion, formal arity, return through nested statements, scoped strict
directives, and illegal duplicates or restricted strict names.

From the workspace root with the pinned compiler and Chromium:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/functions262-harness)
    python3 -B zig-browser-js-core-v4/test/functions262/run.py \
      --harness zig-browser-js-core-v4/zig-out/functions262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --baseline /absolute/path/to/frozen-399-paired-report.json \
      --output zig-browser-js-core-v4/test/functions262/report.json

This profile implements top-level named declarations in one script
transaction. It does not expose function objects, closures, nested/block
functions, function expressions, constructors, dynamic evaluation, the
arguments object, or first-class function values. Script-local declarations
do not escape into later transactions. Fuel and depth bounds are shared
with primitive evaluation and protect recursive calls. This is not an
official full-suite Test262 result.
