# AGENTS.md

- [README.md](README.md) lists the Zig version and packages. Start at a package's `src/root.zig`.
- `zig build audit-map` lists package gates. `zig build audit-map-files` maps files to them.
- `zig build affected -Dbase=origin/main -Dvendor-dir=DIR` tests changes. Append `-- --plan` to preview.
- `zig build check` inside a package checks compilation without running tests.
- [Gate reference](reticle-release-gates/README.md) covers individual gates and offline dependencies.
- Enable the commit and push hooks with `git config core.hooksPath .githooks`.
- Report vulnerabilities as described in [SECURITY.md](SECURITY.md).
