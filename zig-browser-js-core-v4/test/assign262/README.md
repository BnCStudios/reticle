# Paired primitive-assignment slice

Twenty-one unchanged Test262 sources at b0f0d0972a66d8d35665c16edba725889faef15b,
as vendored by WPT 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. Every file is
individually hash-checked. Its copyright statement and Test262 BSD license
are included. The 290 assertions per engine cover logical assignment with
primitive values, short-circuiting across unresolved RHS, arithmetic and
bitwise assignments, Unicode whitespace, and exponentiation assignment.

Twelve original controls are separately reported, including grouping, RHS
evaluation order, mutable and immutable bindings, Number versus BigInt
type errors and syntax preflight even for an inactive branch. Native VM
regressions distinguish runtime host call count and transactional bindings.

From the workspace root, using the pinned Chromium reference and compiler:

    (cd zig-browser-compliance-v5/standards && zig build --prefix ../../zig-browser-js-core-v4/zig-out/assign262-harness)
    python3 -B zig-browser-js-core-v4/test/assign262/run.py \
      --harness zig-browser-js-core-v4/zig-out/assign262-harness/bin/zig-test262-subset \
      --chromium /absolute/path/to/chrome-headless-shell \
      --output zig-browser-js-core-v4/test/assign262/report.json

These are single mode-neutral executions. The VM implements identifier
references, including grouped references, and operates on its primitive
values. It still rejects property writes, destructuring and unsupported
object or function syntax. This slice also covers nullish assignment. The separate coalesce262 suite
certifies behaviors of the standalone nullish-coalescing binary operator.
