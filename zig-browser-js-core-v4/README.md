# Bounded Zig JavaScript core

A native Zig lexer, evaluator, and owned VM state with no external production
runtime dependency. The Python CLI driver and pinned Chromium are test tools.
A freestanding AArch64 object is compile-checked.

```sh
zig build audit -Doptimize=ReleaseSafe -j2 --summary all
zig build
printf '%s\n' "let xs=[1,,3]; xs[5]=8; xs.length" | zig-out/bin/zig-js-core eval
# {"kind":"number","value":6}
```

## Declared subset

- Bounded primitive numbers, strings, BigInt, booleans, null and undefined.
  Numeric and string conversions cover the named implemented operations.
  Strings are stored as valid UTF-8; numeric UTF-16 indexing is implemented
  but isolated surrogate-only string results are not.
- Lexical and var bindings, short-circuit operations, assignments and updates,
  conditionals, loops and switch. Direct named function calls support bounded
  frames and return; there are no first-class closures. Explicit primitive
  throws support try, catch, and finally within their supported grammar.
- Owned ordinary data records and sparse arrays: bounded literals, identity,
  own named and integer property reads and writes, deletion in the admitted
  scope, array length and hole behavior, and narrow own-property/array-brand
  checks. The VM places heap bounds independently of JS array length. No
  third-party code is embedded to represent these values.
- Source is validated before any execution or host callback. The VM publishes
  committed local state only on success. A failed script cannot leave a
  partially-mutated object in state. An authorized host must stage its own
  effects independently.
- Synchronous host calls remain limited to configured dotted paths. A same-root
  local binding shadows host resolution. VM object references do not cross the
  host-call boundary; the CLI can expose a type label, not a heap address.
  An object result from the public CLI is only {"kind":"object"}.

The initial heap stores up to 24 objects and 128 properties, with 48-byte
supported ASCII keys. It is not a garbage collector: a committed object slot
is not recycled just because the script discards its last reference. BigInt
storage (2048 limbs, 4096 bits per value) is reclaimed while a script runs,
before a statement and when a script function returns. Values that existed when
a still-running function was called stay until it returns, so one long native
loop such as reduce keeps each result its callbacks return. Source size, token count,
binding count, recursion depth, string bytes and instruction fuel are
independently bounded. A script also gets `DepthLimit` when the native stack of
its thread runs short, so how deep it may recurse depends on that stack; a run
needs 3 MiB of free stack to start (7 MiB in Debug). Where the engine cannot
find out how large the stack is, every run gets `DepthLimit`: on systems other
than Linux, macOS and Windows, freestanding ones included, and on a Linux
thread other than the first when `/proc/self/maps` cannot be read. Host refusal and engine resource exhaustion are not
catchable JS exception values.

No general prototype chain, getters/setters, descriptors, constructors,
symbols, promise/event loop, modules, eval, network, or arbitrary host object
bindings. The strict-mode parser supports specific documented early errors,
not comprehensive strict semantics. This is not a generic untrusted-script
sandbox or a complete ECMAScript-conformance claim.

## Use

Import src/vm.zig as a Zig module, initialize State to its default value,
and call run(source, null) for pure evaluation. A synchronous Host may be
provided for the restricted allowlist path. The callback returns null to
reject or an allowed Value to return. Treat any host view as valid only during
the callback. Use runBudgetWithPhase when a harness needs the actual failure
phase; do not infer a spec pass from an unsupported syntax rejection alone.

### Native Errors and sparse Array methods

Checkpoint 43 adds direct construction and calls for the standard Error
families in the bounded heap. Error identity, ordinary checked message and
cause reads, and throw/catch work without a dynamic host escape. The
standalone standards executable alone opts into the Test262 fixture error,
and disallowed calls are resolved before any arguments execute.

Native Array construction, branded own-array operations, and a limited
borrowed read path cover holes, length, exact element identity, and checked
data-property access. Forward/backward search distinguish a missing slot
from `undefined`; `includes` uses SameValueZero. Array/prototype mutation,
callbacks, generic object coercion, descriptors and full prototype graphs
are not exposed. The rules are independent of which external fixture
exercises them; no fixture names or expected outcomes live in the engine.

### Callables, sparse callbacks, wrappers, and code units

Checkpoint 44 implements bounded function expressions, arrows, direct
calls and lexical captures for the current source transaction. Array
callbacks execute inside the VM and use the same object identities and
hole semantics as direct code; a later transaction cannot invoke an
earlier source's callable. The CLI emits only a type tag for a callable.
Some strict/sloppy `this` cases and general prototype behavior remain
outside this slice.

Boxed Number, Boolean, and String retain branded primitive values while
ordinary comparisons preserve object identity. JavaScript string
operations preserve UTF-16 code units internally, even unpaired
surrogates; normal host calls and the CLI's UTF-8 projection still reject
isolated surrogates. No application gains the test harness's narrowly
configured heap equality verdict or string inspection flags.
