# Gates

`audit_registry.zig` lists one gate per package. The root build turns each into `zig build test-LANE`, and all of them into `audit` (in order, stops at the first failure) and `audit-each` (reports every failure).

- `zig build audit-map` prints the gates. `audit-map-files` lists every Zig file with the target that tests it, and its line counts.
- `zig build audit-coverage`, which `audit` runs first, fails when a package with a `build.zig`, at any depth, is neither gated nor excluded with a reason, when a gate skips an `audit`, `fmt-check` or `freestanding` step that the package has, when two packages pin different commits of the same repository, and when a package builds on others than the table in the [README](../README.md) says.
- `zig build test-audit-map` tests both programs.
- `zig build test-release-gates -Dvendor-dir=DIR`, also a part of `audit`, reads every source file with [jig](https://github.com/William-BnCRocks/jig). It fails for an unused import and for what [`placement.zon`](placement.zon) forbids: sockets, files and processes in a package that is not there for them, and scripts in other languages. Its rules hold for a new package without a further line. [`placement.allow.zon`](placement.allow.zon) lists the exceptions, each with an exact count and a reason.

`zig build affected` finds the changes since `-Dbase` (default `origin/main`), also those not committed, and runs only the tests that they can reach. jig follows the declarations that a test uses. `-- --plan` prints the choice and runs nothing.

- In packages marked `selects` in the registry it picks files with tests. The others run whole when any file that they build on changes, because their tests start programs or compile other files.
- When in doubt it runs more: a changed `build.zig` runs its package and all that build on it, and a file that no test is known to use runs its whole package. A change outside of the packages, or a base that git does not know, runs everything.
- It does not replace `audit`, which always runs everything.

A gate runs a package's `test` step, format check and freestanding compile, and fails if any of them fails. A package without external dependencies builds against an empty package directory. The others are marked `vendored` and need `-Dvendor-dir`.

For work on one package, run its gate and those of the packages that build on it:

```sh
zig build test-layout test-render test-engine -j2 -Dpackage-jobs=1
```

Each package's build.zig calls [`reticle-build`](../reticle-build/build.zig), which adds the module, its tests and these steps. Its build.zig.zon names the packages it builds on.

The planner publishes each complete Git snapshot once under `.zig-cache/affected-v2`. A plan is reusable for the same base, changed paths and bytes, planner, compiler and options. A hit still launches the selected gates. Delete this cache between invocations to reclaim space.

## Regression reports

Build the runner with `zig build runner -Doptimize=ReleaseSafe` in `reticle-web-tests`. These commands read saved reports without launching either browser.

```sh
zig-out/bin/reticle-web-tests evaluate wpt old.ndjson old-chrome.ndjson new.ndjson new-chrome.ndjson
zig-out/bin/reticle-web-tests evaluate paired old-paired.json new-paired.json benchmark.json
```

The optional last argument for WPT is a JSON array of dispositions, for example `[{"url":"/dom/a.html","subtest":"order","occurrence":0,"reason":"upstream expectation corrected"}]`. Omit `subtest` for a file pass. Occurrences start at zero. A disposition cannot waive missing evidence, newly blank results or new passes with uncaught errors.

Omit the benchmark to check paired results alone. With a benchmark, the correctness hashes must also match across runs, and its executables, viewport, fixtures and timed pages must agree with the new comparison.
