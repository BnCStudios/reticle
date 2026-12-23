# Painted frame proof

This local Zig 0.17.1 test reads a controlled HTML fixture, takes the existing
live form engine's committed view, and sends the same layout snapshot to a
pinned Burin SVG renderer and an action-geometry view.

```sh
zig build audit -j2 --summary all
zig build -Doptimize=ReleaseSafe
./zig-out/bin/painted-frame svg < fixtures/volunteer.html > volunteer.svg
./zig-out/bin/painted-frame geometry < fixtures/volunteer.html
```

Keep this directory beside `zig-headless`, `zig-browser-live-form`, and
`zig-browser-layout`; the build imports their actual source entry points. Burin
is pinned by commit and package hash. When using a pre-existing verified cache,
`zig fetch ../zig-headless/zig-pkg/burin-0.3.0-SQgOl7fWmgDruiaoZfF2Qaq70L7xggZpSu0uzyUITqPn`
seeds the same pin.

The proof draws ASCII text and basic button geometry in a fixed-width vertical
flow. Disabled and off-viewport controls do not get hit geometry. A hit can be
invoked only together with the committed form revision; the form engine checks
that revision. SVG output is read-only. CSS, scripting, forms submitting to a
server, external fonts, links as an action, and browser conformance are not
claimed.

Burin draws text with outlines from DejaVu Sans Bold. They are in the built program and in
`examples/volunteer.svg`, and every copy needs [their licence](LICENSE-dejavu.txt).
