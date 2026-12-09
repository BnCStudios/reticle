# Offline interaction record/replay

This package verifies a fixed synthetic scenario using the actual compiled
Zig live-form WASM and the same JavaScript controller and host event callbacks
used by its demo. Two independently instantiated engines take the modeled
human and agent branches. The verifier re-executes the scenario and requires
the complete byte-canonical trace, not merely a valid prefix or a matching hash.

Keep this package beside `zig-browser-live-form` and `zig-headless`. With
Zig 0.17.1 and Node.js 22+:

```sh
./run-tests.sh
node trace.mjs record > my-run.json
node trace.mjs verify < my-run.json
```

Set `ZIG` to an absolute compiler path when it is not on PATH. The runner puts
the generated WASM and its local cache in this package. `expected.json` is the
reviewable golden record, not the input used to generate the CLI output.

The audit record is structurally allowlisted: ordinal, actor class, authored
operation category, numeric generations, outcome, and whether there was a
selection. It does not emit authored fixture HTML, visible text, raw action
IDs, rejected input, tool state, or timestamps. Verification refuses changed
records, extra keys, reordered steps, truncated streams, and stdin over 16 KiB.
No supplied input is executed. Failures emit a fixed error message.

Eleven transitions cover initialization, disabled controls, failed editor
loads, same-label replacement, detached callback rejection, stale and unknown
agent actions, reference human and agent success, duplicate rejection at the
current revision, and reset. The whole resulting frames and host status agree
after a human-model click and the corresponding agent action; the modeled
human focus goes to status once the chosen control is no longer actionable.

This covers one built-in local fixture, not arbitrary traces. Native pointer,
keyboard, real-browser events and accessibility behavior are **not** verified:
the human branch uses a Node DOM double firing the actual installed listener.
This trace format does not claim Sinebar compatibility, tamper-proof provenance,
remote page execution, or proof of general browser equivalence.
