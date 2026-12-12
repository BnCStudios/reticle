# Parser input ownership and template text closure

The parser now consumes tokenizer-confirmed text-state end tags before
applying the surrounding template's insertion mode. A closed title, style,
script or noframes no longer swallows the following sibling in a template.
Template scripts remain inert. This applies to ordinary parse routes
as well as the bounded local parser-write host.

The new `snapshot-parser-write-origins` diagnostic runs that same
parser-write host. Coordinates are separate from the live DOM and are
always byte ranges with exclusive ends. Each opening tag and attribute
name/value has an original-document range, a local range in an inserted
chunk (numbered by nonempty write batch), or a mixed marker. Empty ranges
are not addressable. Reconstructed formatting elements have no opening
tag span; their retained attribute source does not imply an authored node.
Neither the raw spans in the legacy rows nor the typed provenance grant
navigation or resource authority. Existing bounds and refusal behavior hold.

From the repository root, with Zig 0.17.1 and Playwright:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/parser_write_origin.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --out result.json
```

`CHROME` is the pinned Linux Chrome Headless Shell 158.0.8127.107.
Optionally supply `--baseline` for the compiled parent build (2754006).
The runner fulfills only its fixed loopback document, aborts any other route,
requires exactly one request, and executes only controlled authored JS
with the sandbox enabled. It compares inert template contents, parser-write
DOMs and independent source-byte ownership, with no private sites/assets.
73 source/Chrome writer cases (48 matched on parent), 24 ordinary inert
cases (0 matched on parent), 2 atomic refusals. All 1,956 prior credited
CLI responses stayed byte-identical in separate retention. The authored
tests add no WPT credit; this is not a whole-page render claim.
