# zig-browser-js-v2

Standalone, bounded pure-Zig 0.17.1 ES2020+ JavaScript engine featuring a streaming lexer, Pratt/recursive-descent parser, bytecode compiler, budgeted stack VM, core standard builtins, microtask queue, and host-binding API.

## Modules

The module map at the top of `src/root.zig` says what belongs in each file. Other packages use only what `src/root.zig` exports.

## When the budget runs out

The host can call `resetInstructionCount` and go on using the engine. A built-in that moves the elements of an object finishes that move, for which it can take a bounded number of instructions more than `max_instructions`. Script never gets them: accessors and proxy traps that the built-in calls run with the original budget. If they use it up, the built-in stops halfway, as it does when they throw.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
