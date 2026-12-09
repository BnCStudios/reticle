# Release acceptance gates

Run `./validate.py` to validate the definitions and tracked state. The bundled
status contains definitions only: no browser, network, dependency, or Chromium
result is asserted. Run `python3 -B -m unittest -v` for the synthetic validator
tests. They test the checker, not the browser.

| Gate | Proof |
| --- | --- |
| G01 | Bounded HTML parsing and declared error recovery |
| G02 | Audit, freestanding core, and atomic resource failures |
| G03 | Human render and agent observation share a committed frame |
| G04 | Stale, disabled, wrong-target, and replay rejection |
| G05 | Actual human pointer and keyboard, plus agent parity |
| G06 | Real Burin renderer and accessibility |
| G07 | Real Sinebar and cross-process deterministic replay |
| G08 | Real Sluice controlled loopback navigation and budgets |
| G09 | Document/origin lifecycle and action invalidation |
| G10 | Declared CSS cascade/layout subset and reference output |
| G11 | Declared JavaScript DOM/event subset and safe budgets |
| G12 | Process confinement and synthetic Caisson boundary |
| G13 | Pinned compatibility corpus and explicit gaps |
| G14 | Apples-to-apples Chromium correctness and performance |

## Record evidence

1. Freeze a source revision in status and match it in each receipt.
2. Check in work-in-progress separately: set status to `in_progress` or
   `blocked`. Only `verified` asserts a gate passed.
3. For a verified gate, map each required check ID exactly once to an object
   with a relative JSON `path` and lowercase `sha256`. Use `--evidence-root`
   if the evidence lives outside the status directory. A receipt can be
   referenced by multiple checks if it contains all corresponding results.
4. An execution receipt has `schema: 1`, the required `kind`, a
   `source_revision`, a `run_id`, `runner`, `command`, `exit_code: 0`,
   `checks` mapping asserted check IDs to `"pass"`, and `transcript` with
   a relative path and SHA-256 of the raw run transcript (.log, .jsonl, .tap,
   or .xml). State and test receipts must come from the actual run.
5. Browser receipts also require `collection.surface: "actual_browser"`
   and a browser version, and physical input checks require
   `collection.input: "human_physical"`. Live navigation checks require a
   controlled loopback run. Dependency receipts record the named real
   package, its resolved pin and successful load. The Chromium receipt must
   link a hashed paired scorecard containing actual-browser outcomes.
6. The validator checks evidence lineage, prerequisites, integrity, and
   declarations. It cannot independently authenticate what a collector did.
   Keep the primary output and note what was not performed. No gate licenses
   an unrestricted statement about beating Chromium; scope findings to the
   evaluated workload, versions, environment, and inputs.

An offline DOM fixture, Node/WASM test, or generated click can advance
development and may substantiate its own named checks. None substitutes for
physical interaction, live transport, or run-to-run Chromium parity.
