# Paired primitive switch slice

Eleven unchanged Test262 files are pinned to b0f0d0972a66d8d35665c16edba725889faef15b
from WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. Exact file hashes
and the BSD license are included. The pin covers nine syntax/redeclaration
negatives and two runtime reference negatives; the native runner verifies
the actual error phase and Chromium verifies the standardized error class.

Twelve original controls are separate: nine positive behaviors and three
negative probes. They verify ordered selection across a default clause,
fallthrough without further selector evaluation, numeric/BigInt strict
matching, loop-control propagation, shared scope, and duplicate default
and TDZ errors. Native tests additionally check host invocation counts.

From the workspace root with the existing pinned Zig and Chromium:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/switch262-harness)
    python3 -B zig-browser-js-core-v4/test/switch262/run.py \
      --harness zig-browser-js-core-v4/zig-out/switch262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/switch262/report.json

Scope is the native engine's represented primitive values and binding
types. This is not an eval, object, closure, labels, arbitrary JavaScript,
or complete eval-style completion-value conformance claim.
