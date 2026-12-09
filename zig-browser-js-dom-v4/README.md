# Native scripted page v4

A deliberately bounded, all-Zig browser slice. The native CLI reads locally
provided HTML and builds one styled frame. At a current revision, a named
button with a supported handler can dispatch a typed click into the native
event core. The Zig VM evaluates actual script source and stages DOM edits.
Fresh CSS/layout and the current indices must all succeed before the frame
and next revision replace the old state. No C, Node, added Zig package,
browser plug-in, network access or credentials are used by the runtime.

Use Zig 0.17.1; preserve the source bundle's sibling directory layout.

```sh
zig build -j2
zig build audit -j2 --summary all
zig build audit -Doptimize=ReleaseSafe -j2 --summary all
zig-out/bin/zig-js-page snapshot < fixtures/confirm.html
zig-out/bin/zig-js-page activate 1 confirm < fixtures/confirm.html
zig-out/bin/zig-js-page sequence 1 confirm 2 finish < fixtures/confirm.html
```

JSON includes the committed generation, an SVG text/geometry preview, named
agent actions and clipped rectangles, and the most recent click's cancellation
decision (null before a click). It is an inspection SVG from the same styled
frame, not Burin SVG or an actual platform display. Passing a stale revision
or an inactive control fails with no stdout. Each CLI invocation starts a
fresh page; sequence retains that page internally and emits only the final
frame.

The local fixture binding is an inline `<script data-on-click="id">` on a
unique explicit DOM ID; a button may instead use its HTML `onclick`
attribute (no encoded attribute entities or legacy browser handler scope).
The fixture script binding is not standard JavaScript DOM registration.
Only a target click is bound from page markup here; the shared event core
tests broader event propagation separately. External handlers are rejected.
Unbound scripts and inert handlers do not execute. DOM host calls are:
`dom.getText(id)`, `dom.setText(id, value)`, `dom.isHidden(id)`,
`dom.setHidden(id, boolean)`, `dom.isDisabled(id)`,
`dom.setDisabled(id, boolean)` (buttons) and `event.preventDefault()`.
The last operation records cancellation but there is no native action
default in this fixture. Hidden reads address the boolean attribute, not
computed visibility; eligibility uses computed style. Text reads support
plain leaf text with five named markup entities; writes accept bounded
printable ASCII and are escaped as text, never parsed as inserted markup.
Script bindings are fresh for each dispatch. Unknown host calls, unsupported
targets or JS, and failed relayout do not publish the pending frame.

No general DOM, WPT, Chromium, physical input, arbitrary page JavaScript,
credential handling or security sandbox claims are made.
