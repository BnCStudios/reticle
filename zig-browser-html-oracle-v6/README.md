# Native HTML tree comparison entry point

This Zig executable is the native side of a measured Chromium differential
test. No C, Node, third-party runtime package, or remote input is needed.

    zig build -Doptimize=ReleaseSafe
    zig build audit -Doptimize=ReleaseSafe
    printf '<title>Example</title><p>one<p>two' | zig-out/bin/zig-html-tree snapshot

The default browser-shaped document builder supplies implied html/head/body
and common optional closes, performs bounded table and formatting recovery,
uses raw-text/RCDATA states, decodes character references, and projects
element names, text, and parent ordinals in document order. SVG names and
CDATA use their foreign-content rules for the supported subset. Template
content is separate from the ordinary child tree and is not projected.
Inputs have a byte, node, and depth budget. The builder allocates in the
document arena so returned values remain alive for that document only.

Use `snapshot-strict` to see the prior source-backed, fail-closed parser.
This deliberately leaves the strict renderer and scripted-page parser on
their existing behavior; no live-page CSS/JS behavior is changed here.
The browser projection is not the complete DOM: attributes, full namespace
transitions, detailed form state, individual editing slots, and complete
HTML insertion modes are not all implemented. Chromium itself remains a
local test oracle, not a production dependency.

For consumer-integration experiments, use `zig-html-tree snapshot-dom`.
Its additive schema 2 reports element/text preorder, parents, namespace URIs,
and a bounded, ordered attribute list (first duplicate wins). Start-tag,
attribute-name, and authored-value ranges are UTF-8 byte offsets into the
unchanged source, half-open and excluding attribute quote delimiters. Implied
and reconstructed nodes have no start-tag range; reconstructed formatting
attributes still point to their original source spelling. The old snapshots
retain schema 1 and their existing contracts.

Attribute values decode in the HTML attribute context. Authored attribute
names are folded, and common foreign namespace/casing adjustments are
recorded. This covers the chosen browser-tree subset, not a full DOM: text
spans, template descendants, and complete foreign-content transitions
are not yet exposed. Neither the renderer nor scripted runtime consumes
this projection yet.
