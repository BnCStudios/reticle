# Gates

`audit_registry.zig` lists one gate per package. The root build turns each into `zig build test-LANE`, and all of them into `audit` (in order, stops at the first failure) and `audit-each` (reports every failure).

- `zig build audit-map` prints the gates. `audit-map-files` lists every Zig file with the target that tests it, and its line counts.
- `zig build audit-coverage`, which `audit` runs first, fails when a package with a `build.zig`, at any depth, is neither gated nor excluded with a reason, when a gate skips an `audit`, `fmt-check` or `freestanding` step that the package has, when two packages pin different commits of the same repository, and when a package builds on others than the table in the [README](../README.md) says.
- `zig build test-audit-map` tests both programs.
- `zig build test-release-gates -Dvendor-dir=DIR`, also a part of `audit`, reads every source file with [jig](https://github.com/William-BnCRocks/jig). It fails for an unused import and for what [`placement.zon`](placement.zon) forbids: sockets, files and processes in a package that is not there for them, and scripts in other languages. Its rules hold for a new package without a further line. [`placement.allow.zon`](placement.allow.zon) lists the exceptions, each with an exact count and a reason.

A gate runs a package's `test` step, format check and freestanding compile, and fails if any of them fails. A package without external dependencies builds against an empty package directory. The others are marked `vendored` and need `-Dvendor-dir`.

For work on one package, run its gate and those of the packages that build on it:

```sh
zig build test-layout test-render test-engine -j2 -Dpackage-jobs=1
```

Each package's build.zig calls [`zig-browser-build`](../zig-browser-build/build.zig), which adds the module, its tests and these steps. Its build.zig.zon names the packages it builds on.
