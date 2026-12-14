# Headless search contract

This is a bounded native Zig pilot, not the default browser CLI. It runs one authored local form, with no external sites, JavaScript or compositor. It verifies real action IDs, form edits and GET delivery, Back/Forward history, and rejection of an old ID/revision without changing the page or sending a request.

Build from `zig-browser-styled-runtime-v3`:

```sh
zig build -Doptimize=ReleaseSafe install-search-agent-pilot
```

The optional install step produces `zig-out/bin/zig-owned-search-agent-pilot`. A normal `zig build` still installs only the ordinary browser. Use the repository's pinned Zig and the two exact trusted Noto Sans faces. The verifier checks both font hashes before launching.

To run the replay, call `python3 -B pair_headless.py` from this fixture directory with the absolute binary path and its verified SHA-256 (`--native`, `--native-sha256`), `--fixture "$(pwd -P)/fixture"`, exact regular and bold font files (`--regular`, `--bold`), and a fresh absolute `--evidence` directory. Use `--require-loopback-namespace` when running in a loopback-only namespace whose interface enumeration is available. The supervisor itself binds only an ephemeral 127.0.0.1 listener and will not fetch any external routes. It records its actual HTTP transactions rather than treating a paint digest as network evidence.

A complete replay requires 23 checkpoints and eight exact GETs. It checks native frame and BGRA digests and rejected-stale state. This does not establish compositor output, Windows support, live-site behavior, or WPT/Test262 coverage.
