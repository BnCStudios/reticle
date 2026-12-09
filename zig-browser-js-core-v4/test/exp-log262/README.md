# Paired exponential and logarithm slice

Unchanged Test262 source from b0f0d0972a66d8d35665c16edba725889faef15b
as vendored by WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. All fourteen
source files are hashed, preserve their copyright notices and use the
Test262 BSD license in LICENSE.

From the workspace root, with Zig 0.17.1 and the independently pinned
Chromium reference already available:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/exp-log262-harness)
    python3 -B zig-browser-js-core-v4/test/exp-log262/run.py \
      --harness zig-browser-js-core-v4/zig-out/exp-log262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/exp-log262/report.json

Every upstream file ran once per engine. Eight original controls check
finite cases—including tiny deltas, tolerance for implementation-approximated
transcendentals, and primitive conversion—and two type errors. The originals
are reported separately. This scope does not cover object coercion, arbitrary
scripts, general Test262 conformance, or correct rounding at every input.
