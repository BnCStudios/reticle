# Gates

`audit_registry.zig` lists one gate per package. The root build turns each into `zig build test-LANE`, and all of them into `audit` (in order, stops at the first failure) and `audit-each` (reports every failure).

- `zig build audit-map` prints the gates. `audit-map-files` lists every Zig file with the target that tests it, and its line counts.
- `zig build audit-coverage`, which `audit` runs first, fails when a package with a `build.zig`, at any depth, is neither gated nor excluded with a reason, when a gate names no test step or skips an `audit`, `test`, `fmt-check` or `freestanding` step that the package has, and when two packages pin different commits of the same repository.
- `zig build test-audit-map` tests both programs.

A gate runs the format check and the tests side by side and fails if either fails. A package without external dependencies builds against an empty package directory. The others are marked `vendored` and need `-Dvendor-dir`.

For work on one package, run its gate and those of the packages that build on it:

```sh
zig build test-layout-v2 test-render test-engine -j2 -Dpackage-jobs=1
```

The largest compiles declare their memory, and a gate runs only as many together as fit in `-Dpackage-maxrss` (default 6G).
