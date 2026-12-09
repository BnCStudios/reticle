# Exact pinned boxed primitives and legacy control flow

Both lanes reuse the isolated classic-script reference and fixture admission boundary from `goal-v43/primitive-legacy.py`. They run the original Test262 body, not a rewritten projection, with the exact pinned `harness/sta.js` setup in Chromium. Every source is identified by upstream Git blob and content SHA-256. Every metadata-required sloppy/strict mode must match before a file contributes to the count. The two lanes exclude async/module/raw fixtures, external helpers and negatives; callbacks and arbitrary receiver dispatch are not admitted.

- `legacy-boxed.py` recognizes a closed graph of primitive operations and transaction-owned boxed values. A larger opt-in profile adds own data arrays/records and static primitive-brand checks. No prototype mutation or unrestricted method invocation. Separate authored control outputs test coercion, identity, negative zero, truthiness, UTF-16 indexing and boxed own data. They do not count as Test262 fixtures.
- `legacy-flow.py` recognizes native classic switch and restricted try/catch guarded legacy fixtures. The expanded profile admits also constant false conditions with a proven maximum of one loop iteration and script-scope `var` hoisting. It never evaluates unknown conditions to infer loop termination.

Replay from root, passing the locked Chrome Headless Shell and the standalone native harness used for the version being verified:

```sh
D=zig-browser-compliance-v5/standards/goal-v44
H=wide-conformance-v44/final-engine/bin/zig-test262-subset
python -B "$D/legacy-boxed.py" --repo wide-test262-source \
  --harness "$H" --chromium "$CHROME" --data-aggregates \
  --sealed-inventory "$D/legacy-boxed-mixed-inventory.json" \
  --prior-ids "$D/legacy-before-ids.json" --output "$D/legacy-boxed-final.json"
python -B "$D/legacy-flow.py" --repo wide-test262-source \
  --harness "$H" --chromium "$CHROME" --constant-loops \
  --sealed-inventory "$D/legacy-flow-expanded-inventory.json" \
  --prior-ids "$D/legacy-before-ids.json" --output "$D/legacy-flow-expanded-final.json"
```

To regenerate a sealed census, replace the engine/previous-ID arguments with `--inventory-only` and direct the output to the corresponding inventory JSON. The profile options remain the same. The optional intrinsic-call profile does not admit extra fixtures at this pin.

The separate `legacy-flow-modern.py` replay (same command shape, without
`--constant-loops`, using `legacy-flow-modern-inventory.json`) also requires a
positive assertion count actually observed in Chromium for each successful
mode. This allows real condition-dependent checks without using the sum of
assertions in branches that never execute. Chromium and native counts must
agree, and neither may report an assertion failure or exception.
