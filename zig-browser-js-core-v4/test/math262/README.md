# Paired primitive Math slice

The 11 JavaScript source files are unmodified Test262 cases, pinned to
b0f0d0972a66d8d35665c16edba725889faef15b by Web Platform Tests revision
87fa1c988337be8a0629c8f78d7a89c8d29d8c32 and hashed individually in the
manifest. They exercise integer arithmetic, square and cube root signed
zero and nonfinite inputs, and Math.hypot's handling of zeros, missing
arguments, and Infinity versus NaN. Copyright statements remain in the
fixture files; LICENSE contains the Test262 BSD license.

From the workspace root, with the same Zig compiler and pinned Chromium
reference as the other gates:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/math262-harness)
    python3 -B zig-browser-js-core-v4/test/math262/run.py \
      --harness zig-browser-js-core-v4/zig-out/math262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/math262/report.json

The paired run is one mode-neutral pass per case, not a Test262 feature-set
score. The controlled native unit test separately exercises binary16
rounding, subnormal and large finite norms, and BigInt type errors.

Eight original controls also ran in both engines, separately from the
upstream totals: binary16 ties, just-above-tie rounding without a double
round, negative-zero underflow, and midpoint overflow; very large finite
and subnormal norms; and BigInt-type rejection in the second operand of
imul or after an infinite operand of hypot.
