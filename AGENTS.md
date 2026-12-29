# AGENTS.md

Pointers for agents that work on this repository. Each fact lives in one place; this file only says where.

## Start here

- [`README.md`](README.md): what the browser is, the Zig version, the table of packages and what each builds on.
- `zig build audit-map`: every package gate and its root target. `zig build audit-map-files`: every Zig file with the target that tests it.
- The top of a package's `src/root.zig` sums up its files. Other packages use only what that file exports.

## Check a change

- `zig build test-<pkg>`: the gate of one package, such as `zig build test-css`. Run it for the package you change and for those that build on it.
- `zig build affected -Dbase=origin/main -Dvendor-dir=DIR`: only the tests that your changes can reach, in every package. With `-- --plan` at the end it only lists them.
- `zig build audit-coverage`: every package has a gate, and the README table matches each `build.zig.zon`.
- `zig fmt --check .`: formatting.
- `zig build check` inside a package: compile errors only, without running tests.
- [`reticle-release-gates/README.md`](reticle-release-gates/README.md): all gates, and which need `-Dvendor-dir=DIR`.

## Rules with a home

- Sockets, files, processes and scripts: [`placement.zon`](reticle-release-gates/placement.zon), with its exceptions in [`placement.allow.zon`](reticle-release-gates/placement.allow.zon).
- A new package: one line in [`audit_registry.zig`](reticle-release-gates/audit_registry.zig) and one in the README table.
- A file that is not Zig: one entry with a reason in [`non_zig_allow.zon`](non_zig_allow.zon).
- Commits and pushes: the hooks in [`.githooks`](.githooks), turned on with `git config core.hooksPath .githooks`. CI: [`ci.yml`](.github/workflows/ci.yml).
- Vulnerabilities: [`SECURITY.md`](SECURITY.md).
