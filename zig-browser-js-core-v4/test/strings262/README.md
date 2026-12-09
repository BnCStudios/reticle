# Paired primitive-string slice

Thirty unchanged Test262 sources at b0f0d0972a66d8d35665c16edba725889faef15b,
as vendored by WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. All are
individually hash-checked; their copyright statements and Test262 BSD license
are included. The upstream fixtures cover exact cases of includes, startsWith,
endsWith, lastIndexOf, toString identity and trim. Twelve original controls
are reported separately, including the other supported methods, UTF-16
indexing, chaining, primitive conversion, and two position type errors.

From the workspace root, using the same toolchain and known Chromium binary
as the other restricted paired tests:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/strings262-harness)
    python3 -B zig-browser-js-core-v4/test/strings262/run.py \
      --harness zig-browser-js-core-v4/zig-out/strings262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/strings262/report.json

These are single mode-neutral executions and do not assert full String
prototype compatibility. No RegExp, objects, general property reads, or
object coercion are supported. A slice which would produce a lone UTF-16
surrogate returns InvalidString by design: the runtime and host boundary
represent only valid UTF-8. The native VM also checks that callback-free
budget/surrogate rejections do not publish earlier binding changes.
