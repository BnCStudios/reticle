# Paired nullish-coalescing grammar and behavior

Four unchanged upstream early-error regressions test both directions of mixing
unparenthesized nullish coalescing and logical AND/OR. The runner verifies
InvalidSyntax in the native parse phase with zero assertions, and Chromium
SyntaxError. Ten unchanged positive fixtures cover parenthesized mixing,
bitwise precedence, chains, null/undefined fallbacks and falsy preservation.
The Test262 pin b0f0d0972a66d8d35665c16edba725889faef15b comes from WPT
87fa1c988337be8a0629c8f78d7a89c8d29d8c32 with per-file hashes and license.

With the pinned Zig and Chromium toolchains, build and run from the root:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/coalesce262-harness)
    python3 -B zig-browser-js-core-v4/test/coalesce262/run.py \
      --harness zig-browser-js-core-v4/zig-out/coalesce262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/coalesce262/report.json

The runner handles only these pinned primitive fixtures and does not claim a
general JavaScript or Test262 feature-set result.
