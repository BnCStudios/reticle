# Native JavaScript v92: Symbols and symbol-keyed properties

The Zig VM now stores Symbols as their own primitive kind. Equality compares
identity, not description. Fresh Symbols are distinct even when labeled alike.
The registry lives in the staged VM state, preserving identity across commits
and discarding failed transaction allocations. The bounded dynamic store
admits 96 entries; it does not claim garbage collection or cross-realm
sharing. Well-known values have separate, stable identities and descriptor
attributes.

Plain objects and arrays store actual symbol keys, after indices and string
keys in their own-key roster. Reflect.ownKeys includes them; Object.keys and
getOwnPropertyNames do not. Object.getOwnPropertySymbols, ordinary Get/Set,
descriptor probes, Object.assign, Map/Set identity, for-in exclusion, and
JSON omission run on the same native keys. The Symbol prototype provides
description, valueOf, toString, and the native toPrimitive/toStringTag
properties; default wrappers preserve identity and prototype behavior.
Explicit String(symbol) is distinct from implicit conversion to string or
number. The CLI exposes the result's kind, never an internal symbol ID,
and host callbacks cannot export or import a symbol token.

These changes do not implement blanket well-known protocol dispatch: custom
iteration, species, RegExp matching, weak-reference Symbol keys,
cross-realm behavior and unbounded descriptors remain beyond the tested
scope. The native input limit was unchanged. The discoverer excludes two
oversized Map/Set originals from native admission along with other scope
refusals. The complete inventory denominator is unchanged.

The stock replay uses original bytes and official TestHarness helpers with
all required execution modes in pinned Chromium 158.0.8127.107. The same
Zig VM code executes the native proof; supported fixture assertions get
only real VM comparison results. CLI holdouts are separately executed
against the actual public command; authored cases are never credited as
stock tests. Historical raw diagnostic retention is scope-labeled and is
not claimed as a fresh run of every original wrapper.

## Reproduce

With pinned workspace W, exact old/new sources BASE and NEXT, and scratch
output OUT, copy the scripts in this directory to OUT and copy the prior
goal-js91/release-js-v91.json.gz as OUT/prior.json.gz. Copy the old and new
zig-browser-js-core-v4/src directories to OUT/baseline/src and
OUT/candidate/src respectively.

    bash "$OUT/build.sh" "$W"
    python3 -B "$OUT/discover.py" "$W"
    python3 -B "$OUT/replay.py" "$W"
    python3 -B "$OUT/retention.py" "$W"
    python3 -B "$OUT/seal.py" "$OUT" "$OUT"

The public CLI is independent of fixture-only reporting:

    Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
    "$Z" build-exe -fno-llvm -fno-lld -fstrip -OReleaseSafe "$NEXT/zig-browser-js-core-v4/src/cli.zig" -femit-bin="$OUT/cli"
    python3 -B "$OUT/cli-holdouts.py" "$W" "$OUT/cli" "$OUT/cli-holdouts.json"
