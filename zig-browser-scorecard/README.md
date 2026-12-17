# Paired interaction & exact-head Chromium scoreboard

Two complementary tools live in this directory:

1. **Exact-head Zig scoreboard (`build.zig`, `src/scoreboard.zig`, `src/main.zig`)**:
   Emits a schema-2 exact-head matrix anchored to commit `582a5e533b4e27cfad934133a500227df4d2aa7a` covering `zig-browser-e2e-v1`, `zig-browser-styled-flow`, `zig-browser-session-v3`, and `zig-browser-test-profile-v8`.
2. **Paired interaction scorer (`scorecard.py`)**:
   Scores frozen schema-1 paired experiment logs (`SPEC.json`, `RUNS.jsonl`).

Neither tool is a browser driver or a Chromium benchmark result.

## Strict evidence-class separation

Every row and experiment belongs to exactly one evidence class:

- `offline_fixture`: deterministic offline/freestanding or built-in fixture verification (for example, `zig-browser-styled-flow` and `zig-browser-session-v3` offline replay).
- `real_browser_evidence`: live loopback or actual browser runtime execution (for example, `zig-browser-e2e-v1` live Sluice loopback, `zig-browser-session-v3` live Sluice loopback, and same-machine Chromium runs).
- `standards_compliance`: WPT or reference-oracle conformance suites.

Rules enforced by both harnesses:

- Rows from different evidence classes are never pooled.
- `offline_fixture` and `standards_compliance` runs never earn `chromium_parity_eligible` or speed-comparison ratios.
- Chromium and Windows/Burin rows are marked `untested` with an explicit reason whenever unavailable on the host.
- Parity requires same-machine (`host_id` / `setup.machine` match) verified `real_browser_evidence` runs for both engines on the exact same `head_commit`.

## Zig 0.17.1 verification

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
zig fmt --check build.zig src
zig build matrix
```

`zig build audit` runs `fmt-check`, native unit tests (`src/scoreboard.zig` and `src/main.zig`), `aarch64-freestanding` object compilation of the core (`src/freestanding.zig`), and the `zig-browser-scoreboard` JSON matrix smoke check.

## Python paired scorer

```sh
python3 -B -m unittest -v
python3 scorecard.py examples/synthetic-spec.json examples/synthetic-runs.jsonl
```

Freeze the spec before sampling with schema `1`, `experiment_id`, `kind` (`synthetic_demo` or `actual_browser`), optional `evidence_class` (`offline_fixture`, `real_browser_evidence`, or `standards_compliance`), positive `rounds`, `cases` (`id`, lowercase `fixture_sha256`, exact `expected_outcome`), and equivalent `setups.zig` / `setups.chromium`. Ratios are suppressed unless both engines have complete paired coverage, exact outcomes, zero wrong targets, equivalent setups, `real_browser_evidence`, and at least 20 rounds.
