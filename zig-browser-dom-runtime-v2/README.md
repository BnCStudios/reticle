# zig-browser-dom-runtime-v2

Standalone, bounded, pure-Zig 0.17.1 interactive web page session, live mutable DOM, W3C event dispatcher, form state/submission builder, virtual-clock event loop, and navigation controller.

## Modules

The top of `src/root.zig` says what belongs in each file. The main ones:

- `src/dom.zig`: Mutable DOM loaded from `zig-browser-html-v2` with `getElementById`, `getElementsByTagName`, `getElementsByClassName`, `querySelector`/`querySelectorAll` (backed by `zig-browser-css-v2`), attributes, `classList`, `textContent`, `innerHTML` (get & re-parsed set), tree mutations, and a dirty generation counter.
- `src/events.zig`: Bounded W3C DOM event dispatcher supporting capture, target, and bubble phases, `stopPropagation`, `stopImmediatePropagation`, `preventDefault`, and `once` listeners.
- `src/forms.zig`: Live form control state (`value`, `checked`, `selectedIndex`, `disabled`), checkbox/radio toggling, and GET/POST form submission request building via `zig-browser-net-v1`.
- `src/session.zig`: Pluggable `Fetcher` vtable, deterministic `MockFetcher`, cookie jar integration via `zig-browser-net-v1`, `navigate`, relative URL/redirect resolution, session history (`back`/`forward`/`pushState`/`replaceState`), bounded virtual-clock timer/microtask loop (`setTimeout`/`clearTimeout`/`queueMicrotask`/`tick`), and `<base href>`-aware subresource discovery & fetching.
- `src/tests.zig`: End-to-end session, DOM/CSS/event/form/history/timer tests, negative/bounds tests, and `FailingAllocator` OOM sweep.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding
```
