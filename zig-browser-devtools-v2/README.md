# zig-browser-devtools-v2

Standalone, bounded, pure-Zig 0.17.1 headless automation & Chrome DevTools Protocol (CDP)-compatible JSON-RPC 2.0 router and batch CLI (`zig-browser-devtools`).

## Modules

The top of `src/root.zig` says what belongs in each file. The main ones:

- `src/json_rpc.zig`: Bounded JSON-RPC 2.0 request parser, response/event serializer, standard CDP error codes, and asynchronous event queue (`Page.loadEventFired`, `Console.messageAdded`, `DOM.documentUpdated`).
- `src/a11y.zig`: Structured ARIA/semantic accessibility tree builder (`Accessibility.getFullAXTree`) with roles, accessible names, live form values, focusability, bounding boxes, and children.
- `src/session.zig`: Headless `DevToolsSession` implementing `Page`, `Emulation`, `DOM`, `CSS`, `Runtime`, `Console`, `Input`, and `Accessibility` CDP domains backed by `zig-browser-dom-runtime-v2`, `zig-browser-render-v2`, and `zig-browser-js-v2`.
- `src/cli.zig`: Batch scriptable CLI (`zig-browser-devtools`) reading newline-delimited JSON-RPC commands from stdin or a script file and emitting JSON-RPC responses and events to stdout.
- `src/tests.zig`: Multi-command CDP session integration tests, PNG base64 decode verification, negative/bounds tests, and `FailingAllocator` OOM sweep.

## Verification
```sh
zig build
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
