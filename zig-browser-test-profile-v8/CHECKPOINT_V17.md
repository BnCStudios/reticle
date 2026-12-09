# Zig browser checkpoint 17: transaction-owned BigInt

This implements BigInt as a separate numeric type in the native Zig VM.
Arithmetic uses fixed-workspace Zig standard-library multiprecision
operations. There is no C dependency, floating-point integer substitute,
or dispatch on test inputs.

## Values and rollback

The VM stores sign and a generation-stamped reference in each BigInt value.
Exact limbs are immutable and owned by a bounded transaction store. Successful
execution compacts only live bindings and the returned value. On syntax,
runtime, fuel or storage failure, the previous state and its handles stay
intact. A successful commit invalidates older handles to that VM. Ordinary
host callbacks do not receive these handles; the test adapter may inspect
values synchronously through a borrowed equality view and cannot return a
VM-owned handle. Page actions still stage their journal until the VM and
render candidate succeed.

Supported primitives include decimal/radix literals, arithmetic including
integer division and exponentiation, signed bitwise operations and shifts,
comparisons, updates, primitive conversion, and `BigInt.asIntN/asUintN`.
Division by zero and negative exponents give a typed RangeError; mixing
Number and BigInt in arithmetic gives a typed TypeError. Returning a BigInt
through the diagnostic CLI encodes its exact decimal value as a string,
never lossy JSON numeric serialization. This is the CLI's diagnostic format,
not the ECMAScript JSON serialization API.

The current profile has a 4,096-bit per-value limit, finite per-script limb
storage, and work fuel charged before expensive operations. Limits are
explicit and are not reported as standards passes. The ordinary VM string
budget is now 1 KiB, including nonnumeric strings; the existing page journal
retains its own 256-byte edit bound. The 1 MiB stack consumer smoke verifies
exact 4,096-bit output and a live styled action.

## Evidence

- The **identical** checkpoint-16 Test262 enrollment improves
  **384 → 399/399**, with the old path IDs, byte hashes, expectations and
  pinned Chromium observations unchanged. Separate phase-aware global
  scripts match **399/399 non-strict** and **396/396 strict**.
- The separately inventoried built-in and literal BigInt directories
  have 136 standalone files: 63 in the closed primitive adapter, 73
  outside; 37 newly exercised files outside the frozen 399.
  All **126 eligible case-modes** passed. It is not full Test262 or full
  ECMAScript BigInt coverage.
- Chromium agreed with independent expectations in **175 authored and
  seeded BigInt cases** (including 513-bit operands and typed errors);
  the portable v16 baseline rejected all 175 and v17 matched all 175.
  A separate seeded suite matched **94/94** width wrapping and error
  controls. These scores are not added to Test262 totals.
- Native rollback and bounded arena tests, direct arithmetic invariants,
  and real styled browser tests cover successful commit and staged edit
  rollback. The existing Chromium stable-action comparison is unchanged.

BigInt object wrappers, prototype methods, and the full Test262 harness remain out of scope.
There is no claim of browser-wide parity or full coverage of strict mode,
object coercion, TypedArray, WebAssembly, and other BigInt consumers. HTML
and CSS were not changed in this checkpoint.

## Reproduce

Use Zig 0.17.1. Run `zig build audit -Doptimize=ReleaseSafe -Dcpu=baseline`
in `zig-browser-js-core-v4` and `zig-browser-styled-runtime-v3`. From
`zig-browser-test-profile-v8` use `test-extended`, `test-test262-modes` and
`test-test262-bigint` with the existing pins. The standard adapters in
`zig-browser-compliance-v5/standards` include the exact baseline,
independent replay, width, additional upstream BigInt directory, and
1 MiB stack drivers. Use `--help` for path arguments. Reproduce on the same
Chromium binary as the reports. Unsupported and out-of-scope cases remain
reported independently.
