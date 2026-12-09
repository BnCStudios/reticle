# Paired interaction scorecard

`python3 scorecard.py SPEC.json RUNS.jsonl`; tests: `python3 -B -m unittest -v`.
This is a scorer, not a driver or a Chromium benchmark result.

Freeze the spec before sampling. Use schema `1`, `experiment_id`, `kind`
(`synthetic_demo` or `actual_browser`), positive `rounds`, and `cases` with
`id`, lowercase `fixture_sha256`, and `expected_outcome` (exact JSON).
Supply `setups.zig` and `setups.chromium`, each with `version`, `machine`,
`protocol`, `workload`, and `sampling`. Freeze fixture assets and external
state together behind the fixture hash. Document cold/warm state, task timing
boundaries, clocks, order, resource constraints, and actor instructions in
the protocol identifiers' backing record. Compare cold and warm separately.

Emit one JSON object per engine, actor (`human` or `agent`), case, and round
(1-based) with `experiment_id`, `kind`, `engine`, `engine_version`,
`setup` (the four common fields), `actor`, `case`, `round`,
`fixture_sha256`, `outcome`, and `latency_ms`. An observed failure should
still have its actual outcome and elapsed time. Omit a row only when it
was not observed. Keep `wrong_target_actions` (wrong control actually
activated), `stale_rejections` (reject before action), `retries` (attempts
after the first), `observation_count`, and `observation_bytes` (sum of
delivered observation payload byte lengths) as distinct integer counters.

The scorecard reports median and nearest-rank p95 per fixture and actor.
Ratios are suppressed unless both engines have complete paired coverage,
exact correct outcomes, no wrong targets, equivalent declared setup, and
at least 20 rounds. Synthetic demos never qualify. This checks declared
provenance, not whether the collector really exercised a physical pointer,
keyboard, or browser runtime. Human timing requires a human collector.

Example: `./scorecard.py examples/synthetic-spec.json examples/synthetic-runs.jsonl`.
