# CSSOM checkpoint 57

This lane verifies **45 specified and 14 computed** complete, unchanged
original WPT variants against the same pinned Chromium and WPT used by
the checkpoint. Of these, 58 changed native behavior relative to v56.
Geometry, clipping, motion rendering, top-layer interaction, counter
painting and full stylesheet cascade are separate from this value
serialization proof.

## Native Zig changes

- Grid track declarations now distinguish explicit and implicit track
  lists, fixed/flexible/intrinsic breadths, line-name groups, bounded
  repeat, and floor/ceiling rules for minmax. Grid shorthands preserve
  track-area row boundaries, validate rectangular named areas and
  serialize implicit-flow values separately. Resolved implicit tracks
  retain percentages and use the actual target's font context. The
  CSSOM lane does not claim used explicit Grid geometry or subgrid.
- Motion values include anchor and position grammar, signed distances,
  angle conversion, ray construction, shorthand and shape()-command
  serialization. Relative and absolute points remain typed, Bézier
  control origins do not get conflated, arc flags are canonicalized,
  and computed shape coordinates resolve real font-relative lengths.
  A path/resource value with unsupported semantics is still refused.
- Angle/time expression modes preserve dimensional type: ordinary
  length expressions do not acquire angle/time units; computed
  transition timing values convert to seconds. Font-style oblique
  specified math and pure counter declaration lists use independent
  syntax, preserving unsupported distinction for unproved escapes or
  resources.
- Additional declaration work includes Flexbox balance wrap, table
  border spacing, margin trim, text-fit, view-transition class/group,
  and scroll-marker-group properties. Overlay computes to none for the
  bounded fresh targets outside the top layer.

## Evidence

Run from the pinned corpus workspace. Both scripts assert the exact
Chromium executable SHA. They reopen exact WPT files from the pin,
require every original assertion, check native round-trip and run
original bytes on a closed loopback with the stock harness scripts and
Chromium's sandbox. Negative-only CSSOM fixtures need real positive
proven support for the property; not-run and reference gaps do not earn
credit. No browser engine or C dependency was added.

- Specified: 146/246 previously uncredited closed candidates completed
  natively. 45 complete both-engine original fixtures earned credit.
- Computed: 38/103 previously uncredited closed candidates completed
  natively. 14 complete both-engine original fixtures earned credit.
- Full v56 native retention: **493 specified +149 computed +21 color =
  663/663**, zero losses. This retention preserves prior Chromium
  witnesses; it is not a claim that all 663 were rerun in Chromium here.

The native replay executables are built from
`zig-browser-style/src/cssom_probe.zig` (with `cascade` import) and
`zig-browser-style/src/cssom_computed_probe.zig` in ReleaseSafe. Run
`replay-cssom-specified.py --corpus-root "$PWD" --ledger PREVIOUS_LEDGER
--native NEW_SPECIFIED --baseline PREVIOUS_SPECIFIED --chromium
CHROMIUM --output REPORT.json.gz`. Compute with
`CSSOM_CORPUS_ROOT="$PWD" python replay-cssom-computed.py --kind
computed --all-admitted --ledger PREVIOUS_LEDGER --native NEW_COMPUTED
--baseline PREVIOUS_COMPUTED --chromium CHROMIUM --out REPORT.json.gz`.
Use checkpoint 56's `release-css-progress.json` as `PREVIOUS_LEDGER`.
Both accept `--known-report` for exact reruns of the already paired
winner roster. The integrated Zig profile `zig build
test-cssom-retention` compiles the specified, computed, and color
native probes directly; pass the exact WPT source, git and sealed
inventory build flags.
