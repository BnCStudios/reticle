# zig-browser-js-v2

Standalone, bounded pure-Zig 0.17.1 ES2020+ JavaScript engine featuring a streaming lexer, Pratt/recursive-descent parser, bytecode compiler, budgeted stack VM, core standard builtins, microtask queue, and host-binding API.

## Modules
- `src/lexer.zig` — ES2020+ tokenizer supporting decimal/hex/octal/binary/scientific numbers, single/double-quoted strings with escapes, template literals with `${...}` interpolation, operators (`===`, `!==`, `**`, `??`, `?.`, `&&`, `||`, `=>`, `...`, bitwise, compound assignments), comments, and input/token limits.
- `src/parser.zig` — Arena-backed AST and Pratt/recursive-descent parser for `let`/`const`/`var`, destructuring & spread/rest, functions & arrow functions, `class`/`extends`/`constructor`/methods/`new`, `if`/`else`, `while`/`do..while`/`for`/`for..of`/`for..in`, `switch`/`case`, `try`/`catch`/`finally`/`throw`, ternary, optional chaining `?.`, and nullish coalescing `??`.
- `src/value.zig` — Tagged `Value`, lexical `Env` closures, prototype-chained `JsObject`, `JsArray`, `JsFunction`, `JsNativeFn`, `JsMap`, `JsSet`, `JsPromise`, `JsError`, and arena-backed `Heap` enforcing object and string byte budgets.
- `src/compiler.zig` — AST-to-bytecode compiler emitting compact `Chunk` instruction streams.
- `src/vm.zig` — Budgeted bytecode VM (`max_instructions`, `max_call_depth`, `max_heap_objects`, `max_string_bytes`, `max_microtasks`) with exception unwinding, microtask draining, `console.log` capture, and host callback binding (`defineHostFn`, `setGlobal`).
- `src/builtins.zig` — `Object`, `Array`, `String`, `Number`, `Math`, `JSON`, `Map`, `Set`, `Promise`, `Error`/`TypeError`/`RangeError`, and `console`.
- `src/root.zig` — Public `Engine` facade.

## When the budget runs out

The host can call `resetInstructionCount` and go on using the engine. A built-in that moves the elements of an object finishes that move, for which it can take a bounded number of instructions more than `max_instructions`. Script never gets them: accessors and proxy traps that the built-in calls run with the original budget. If they use it up, the built-in stops halfway, as it does when they throw.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
