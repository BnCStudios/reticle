# HTML tree observation: the remaining nine inert parser cases

This checkpoint makes the rich metadata and template-content observation available
in ordinary script-disabled HTML parser mode:

```sh
zig-html-tree snapshot-parse-inert < page.html
```

The command shares the pure Zig parser and observation schema of
`snapshot-parse-scripting-enabled` but turns the parser scripting flag off. The
oracle never executes scripts or fetches style or image resources in either
mode. No runtime HTML execution, network behavior, renderer support, or general
HTML compliance follows from this test. This validation covers previously
unmeasured parsing behavior; it does not add tree-builder rules.

The nine original WPT examples span a script-data null, escaped script end tags
and raw text, stylesheet text and an associated comment, nested template
contents at EOF, and an unfinished quoted attribute at EOF. The exact pinned
fixture records are read as data. The Chromium comparison parses an unattached
document using DOMParser with a restrictive policy and does not evaluate their
script text. The document projector preserves doctype, comments and template
content position. The six originals that require executed scripts are never
used as Chromium reference inputs here. Seventeen upstream/Chromium
disagreements are not credited.

Input sources: WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; each of the 62
files is checked against its pinned Git blob SHA; selected original source
bytes are checked against the v81 exact ledger. The independent browser shell
is pinned by SHA-256. Both binaries are supplied manually. Build the exact
v81 and v82 oracle with `zig build -Doptimize=ReleaseSafe` from
`zig-browser-html-oracle-v6` or compile directly with its `dom` import. Run
`sh run82.sh` with full paths to the two exact binaries and resources.
