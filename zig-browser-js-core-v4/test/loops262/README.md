# Paired classic loop-control slice

Twenty unchanged Test262 files are pinned to b0f0d0972a66d8d35665c16edba725889faef15b,
as vendored by WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32, and verified
by file hash before execution. They cover classic for loop conditions,
lexical and var declarations, nested loops, break, continue, and four
unlabeled abrupt-control syntax errors (native phase is verified directly).
Eight original controls separately exercise while, do-while, for update
order, nested control flow, and for-head scope. Native tests additionally
verify that an exhausted loop rolls back transactional VM bindings.

From the workspace root, with the existing pinned Zig and Chromium:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/loops262-harness)
    python3 -B zig-browser-js-core-v4/test/loops262/run.py \
      --harness zig-browser-js-core-v4/zig-out/loops262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/loops262/report.json

The VM uses a preflight pass and restores only parser position between
iterations; live execution fuel never resets. This subset does not support
labels, closure capture, comma expressions, for-of, for-in, or complete
eval-style completion values. In particular, loop-head lexical state is
private to the loop, but the implementation does not claim independent
per-iteration environment capture without a function implementation.
