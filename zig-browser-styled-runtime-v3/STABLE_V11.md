# Move 37 experiment: one tree revision for HTML, CSS, JS and agent actions

The existing browser entry point has an opt-in `--stable` mode. It parses
the HTML once with the browser-shaped parser. CSS reads predecoded names,
attributes and text from that tree; it never opens an HTML tag by byte
offset. The same tree supplies the JavaScript host's element identities.

**An action address is `(generation, key)`.** `key` is the opaque stable
node ID, not the frame-local numeric `id` nor the HTML `id` attribute.
A surviving element keeps its key when CSS moves it or JavaScript changes
its text. A clone is a fresh node with a fresh key and no authored source
span. A request for an old generation is stale, even when the key survives.
Keys are scoped to one document session and are not cross-navigation tokens.

The JS VM stages bounded typed edits. The candidate is restyled and sent
through layout and Burin paint before publication. If any stage rejects it,
the previous snapshot and ID allocator remain intact. No mutation in this
path serializes or reparses HTML. The old default and `--scripted` remain
unchanged. Only ASCII output, HTML namespace, simple leaf text edits,
visibility on section/button, and text-only button cloning are covered.
The `data-on-click` host is an experimental fixture contract, not a claim
to general DOM/JS or standards compatibility. No new production dependencies.

## Run on your own checkout

With Zig 0.17.1, from this directory:

    zig build audit -Doptimize=ReleaseSafe
    zig build test-stable -Dchromium=/absolute/path/to/chrome-headless-shell -Doptimize=ReleaseSafe
    zig build -Doptimize=ReleaseSafe
    ./zig-out/bin/zig-styled-browser snapshot --stable < tests/fixtures/stable_flow.html
    ./zig-out/bin/zig-styled-browser snapshot --stable --activate 1 14 --activate 2 17 < tests/fixtures/stable_flow.html

The CLI also accepts the established Sluice loopback port instead of
`snapshot`. The paired test executes the same trusted local fixture's JS
handler strings in Chromium through an equivalent tiny host. It compares
four consecutive revisions: implicit paragraph closing; revealing a
32-pixel panel; changing a button label to “Done & ready”; replacing
that button with a visually identical clone. Chromium hit-tests each
button and records live DOM object identities. The Zig test matches action
rectangles/labels and verifies the exact Burin rectangle and authored color,
survival/retirement of keys, stale requests, and a working replacement key.
It does not assert cross-engine pixel or typography equality. Native unit
tests separately prove complete rollback after a staged edit causes layout
failure, plus provenance and monotonic, non-recycled clone keys.
