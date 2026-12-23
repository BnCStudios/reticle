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

## Independent package checks

From the repository root, `zig build audit-map` maps each package audit to
a runnable root target. `zig build audit-map-files` shows the current Zig
source-file inventory and the owning package's test target. Line counts
are informational: total physical lines, lines covered by top-level test
declarations, and other lines. The map does not claim per-file coverage or
set size caps. `zig build test-audit-map` checks the source accounting and
the registry check below.

`audit_registry.zig` lists the gates. `zig build audit-coverage`, which
`audit` runs first, fails when a package with a `build.zig`, at any depth,
is neither gated nor excluded with a reason, when its gate names no `test`
or `test-*` step, or when its gate skips an `audit`, `test`, `fmt-check` or
`freestanding` step that the package has. It also fails when two packages
pin different commits of the same repository. It does not search dot directories, `zig-cache`,
`zig-out`, `zig-pkg`, `node_modules` or the vendor directory. Packages without
external dependencies build against an empty package directory; the others
are marked `vendored` and need `-Dvendor-dir`. A gate runs its format check
and its tests side by side and fails if either fails.

For work that changes independent packages, request only the needed
audits. For example, this runs the actual layout and loopback package
audits with independent format checks and one compiler job per package.
The largest compiles declare their memory, and a gate runs only as many
together as fit in `-Dpackage-maxrss` (default 6G):

```sh
zig build test-layout test-loopback -j2 -Dpackage-jobs=1 -Dvendor-dir="$VENDOR"
```

The original all-package `audit` stays ordered so small build hosts do not
compile every package together. It stops at the first failure; `audit-each`
runs every gate regardless, one at a time with `-j1`. Running isolated checks does not replace
the integrated reference-browser and retention checks in the release gate.
Treat the inventories as a way to find and verify owner boundaries, not a
reason to split a cohesive algorithm or weaken its tests.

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

## First evidenced blocker for the frozen archive

`archive_trace.py` separates missing capture inputs, runtime refusals, flat
snapshots, and paired first-frame pixel differences. It verifies the input
receipts against the already published release receipt. It is a reporting
step, not a browser run, and a zero exit code means the evidence was
consistent, **not** that the browser passed. All of these cases leave the
interactive journey untested. A successful or flat snapshot must name its PNG
and decoded RGB digests. The same pixel delta must appear in both the archive
execution and visual receipts. If request traces differ, pixel equality alone
is not static-frame equivalence. A named CSS admission reason (and its rule/byte
location, if present) is reported separately from the CLI wrapper error; a
stale release receipt cannot bind a newer replay. Do not incorporate a secondary font profile
into the primary comparison as if it ran with the same inputs.

From the repository root, regenerate the wave 359 baseline classification:

```sh
evidence=zig-browser-compliance-v5/standards/archive-trace-wave362
python3 -B zig-browser-release-gates/archive_trace.py \
  --revision e5e9da5ae6b249d9ace25f31ee0c3ad562ca69d0 \
  --release zig-browser-compliance-v5/standards/native-transfer-positioned-svg-wave359/receipt.json \
  --replay "$evidence/ten.json" --visual "$evidence/visual.json"
```

The revision is caller-supplied provenance: use the revision from which the
release receipt was obtained, not the revision of this reporting tool.
For a new run retain the same-input Chromium and product binary receipts,
then supply the new release receipt and corresponding replay. This
adapter currently reads the linked scripts-off archive schema only; it is
not a substitute for the normal product integration and Chrome story gates.

For a font-enriched **refusal** diagnostic, pass `--font-supplement`
with the sealed font replay report. The release receipt must name its
SHA-256 under `evidence_sha256["font-site.json"]`, and the visual receipt
must independently name the same `font_receipt_sha256`. This validates
the separate same-document and stylesheet identities, request sequence,
pinned fonts, Chrome executable, and atomic native refusal. It never
changes the primary archive count or claims an additional pixel match.
