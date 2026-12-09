# Zig event lab: trusted fixture only

```sh
zig build audit --summary all
zig build
./zig-out/bin/zig-event-lab activate 1 7 agent
./zig-out/bin/zig-event-lab activate 1 7 agent --work-limit 5  # WorkLimit, no output frame
```

Requires Zig 0.17.1, Python 3 for integration tests and an already installed trusted Node executable on the build machine's PATH (verified with 24.22.3). No package manager install, network request, credential handling or supplied webpage code occurs.

The CLI first validates an activation against the fixed fixture's observed revision 1 and target 7. It sends only compiled-in fixture source and validated modality tags into a fresh Node process (no shell, inherited Node options or input scripts). A real EventTarget listener receives the typed activation. Node observes: synchronous listener → dispatch return → queueMicrotask callback → Promise reaction → setImmediate callback → microtask scheduled in that next turn. Its bounded reply is validated by Zig, then its single permitted typed update commits exactly once. The miniature SVG and agent projection come from that same revision and label in the same Zig frame; an invalid activation or result cannot emit a partial success. Per-process stdin is ignored, stdout and stderr each capped to 1 KiB, timeout three seconds. The optional work limit permits zero to six prescribed trace steps (default six). The trusted script stops recording at the first disallowed step and returns a sealed partial trace. Zig validates the exact prefix, reports WorkLimit, and publishes neither view. This is a fixture operation budget, not a CPU/instruction limit for arbitrary JavaScript. The one-turn driver starts from the same initial fixture each invocation; same-process rejection of reused revision is verified by core tests. The three modality inputs are typed fixture tags, not physical pointer events or external MCP calls.

This does not implement a page JavaScript engine, real browser task queues, general DOM events, checkpoints between intermediate operations, runtime process isolation or a sandbox. The fixed source is trusted, Node resolves via the developer's PATH, and the fixture uses Node setImmediate; its measured callback order is not a Chromium compatibility or performance result. SVG is a small fixture rendering, not Burin pixel output.
