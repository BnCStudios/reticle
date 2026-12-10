# Native JavaScript v91: optional chains and logical assignment

The native VM implements optional reads and calls on its represented values,
including null/undefined short-circuiting of chained calls, computed keys,
and arguments. It preserves the method receiver through grouping, but
not through a comma or conditional expression. The lexer keeps the decimal
ternary lookahead distinct from the optional-chain punctuator. The bounded
optional identifier decoder admits escaped ASCII names and rejects incorrect
identifier starts. It also rejects optional-chain assignment/update and
directly attached tagged templates as parse errors.

Selected logical assignment performs NamedEvaluation on anonymous functions,
arrows and classes when the target is a binding. Unresolvable reads and
immutable writes raise ECMAScript-branded exceptions instead of exposing an
internal VM refusal when caught by script. All RHS evaluation is still
skipped on a short circuit, and a failed transaction cannot publish partial
state.

This does not implement optional-chain forms involving private properties,
async, super, new.target, eval, arbitrary direct constructor members or
template execution. Symbols, Unicode identifier bindings and complete
Reference Record routing are outside this slice. The CLI holdouts are a
separate proof and are not counted as stock tests.

- **8,402 / 53,832** verified pinned Test262 files overall.
- **48** newly measured exact files across **90** required modes. Of those,
  32 required behavior changes (17 optional-chaining, 15 logical assignment)
  and 16 already passed on the published baseline. All admitted passes
  execute the original source unchanged in pinned Chromium 158.0.8127.107.
- All 8,354 previously scored source IDs are retained; all 16,573 raw
  diagnostic mode outcomes matched the published baseline, including
  15,840 successes. The raw comparison is not a rerun of every historical
  wrapper.
- 179 ReleaseSafe VM/package tests, 16 CLI tests and 13 authored CLI holdouts pass.

The executable used for stock measurement is an isolated native harness;
the public CLI comparisons run the separately built zig-js-core eval binary.
The harness is not used as a substitute for CLI smoke testing. Negative stock
cases require Chromium SyntaxError and native InvalidSyntax in the parse
phase, never a generic UnsupportedSyntax or a runtime refusal.

## Reproduce

With pinned corpus workspace at W, original Git byte snapshots available as
BASE and NEXT, and scratch directory OUT, copy this directory's scripts into
OUT, and copy the prior goal-js86/release-js-v86.json.gz as OUT/prior.json.gz.
Copy BASE/zig-browser-js-core-v4/src to OUT/baseline/src and the corresponding
NEXT path to OUT/candidate/src. The manifest discovery and replay verify raw
stock test bytes from the pin in W/wide-test262-source.

    bash "$OUT/build.sh" "$W"
    python3 -B "$OUT/discover.py" "$W"
    python3 -B "$OUT/replay.py" "$W"
    python3 -B "$OUT/retention.py" "$W"
    python3 -B "$OUT/seal.py" "$OUT" "$OUT"

Build the ordinary CLI independently:

    Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
    "$Z" build-exe -fno-llvm -fno-lld -fstrip -O ReleaseSafe       "$NEXT/zig-browser-js-core-v4/src/cli.zig" -femit-bin="$OUT/cli"
    python3 -B "$OUT/cli-holdouts.py" "$W" "$OUT/cli" "$OUT/cli-holdouts.json"
