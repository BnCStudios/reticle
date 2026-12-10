# CSSOM declaration state: background positions and image layer matching

Eight unchanged pinned CSS WPT URLs are newly verified against the complete
v88 ledger (40,514 inventory total). Three need the new native behavior:
background position declaration, X/Y longhand state, and computed position
after shorthand overwrite. Five are previously implemented behavior measured
for the first time in this ledger: background repeat axis/list serialization,
legacy RGB syntax, OKLCH, a linear gradient, and transform whitespace.
The eight complete originals exercise 24 stock TestHarness groups and 84
native assertions in total. The exact v88 probe does not pass the three
implementation gains and passes the five newly measured tests.

The bounded Zig CSSOM block now maintains separate X/Y values, honors
shorthand expansion, reset and invalid mutation behavior, reconstructs
declared values with priority and partial-layer semantics, and resolves
computed position based on the actual number of image layers. Position lists
repeat independently on each axis or are cut down to the image roster.
The ordinary single-layer background adapter tracks its image, position,
size, repeat and color components without loading any image. Multi-image
background *shorthand* and more complex one-layer combinations remain
outside this change; individual image and position lists are separate.
Computed inheritance and revert/revert-layer need a wider cascade context.
This is a native declaration-module result, not newly verified painting or
DOM CSSOM bindings.

Eleven of 13 authored holdouts match all observed values; the other two
preserve declared values but explicitly refuse computed layer rollback and
repetition of a far-edge offset into later image layers, respectively.
Neither authored match nor refusal enters the inventory. All 217 scoped
ReleaseSafe native tests pass. The exact comparator is Chromium
158.0.8127.107 (SHA-256 b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614).
Scoring runs unchanged originals in pinned headless Chromium 158 and checks
all of the projected native operations for each original. The replay verifies
the original WPT Git blob, manifest variant and support harness files.

## Repeat

Use the official workspace corpus and the pinned Zig compiler and Chromium.
Run from a scratch directory, without enabling arbitrary external requests:

    Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
    S="$R/zig-browser-compliance-v5/standards"
    A="$S/cssom-background-v89"
    C="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
    "$Z" build-exe -fno-llvm -fno-lld -OReleaseSafe       "$R/zig-browser-style/src/cssom_tokens_probe.zig" -femit-bin="$OUT/cssom"
    python3 -B "$A/replay.py" --standards "$S" --corpus-root "$W"       --ledger "$S/goal-css88/release-css-all-v88.json" --native "$OUT/cssom"       --chromium "$C" --output "$OUT/exact.json.gz"
    python3 -B "$A/authored.py" --native "$OUT/cssom" --chromium "$C"       --output "$OUT/authored.json.gz"

The Replay v88 CSSOM script under goal-css88/cssom-state reruns the six v88
and, with its --retain flag, the 25 exact v87 originals using the same probe.
