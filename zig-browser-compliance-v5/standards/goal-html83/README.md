# v83 HTML serialization and tokenizer modes

The new pure Zig serializer implements the HTML fragment serialization algorithm on a bounded preorder serialization tree. It emits canonical namespaced attributes, escapes text and attribute values, respects raw-text parents and the parser scripting flag for noscript, keeps template contents, preserves node order and comments, and suppresses HTML-void descendants and end tags without conflating similarly named foreign elements. It is not a sanitizer. The existing HTML parser and render entry points retain previous defaults.

The local oracle exposes three operations:

- `zig-html-tree serialize-element <inner|outer> <id|@body> [child-element-index] <disabled|enabled>` takes HTML input bytes as UTF-8 and serializes a selected element or its child.
- `zig-html-tree serialize-fragment <html|svg|math> <context-local-name> <disabled|enabled>` takes HTML input and serializes the inert contextual fragment. Both scripting modes are parser states only.
- `zig-html-tree serialize-tree <inner|outer> <disabled|enabled>` takes a JSON preorder serialization tree with `rows` and an element `root` index. This is a DOM-data adapter, not an XML parser, DOM runtime, or HTML sanitizer. No operation executes page inputs or does network I/O.

## Tests and separation of claims

Exact WPT pin `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, stock headless Chromium pin 158.0.8127.107. All selected fixtures and the needed common.js match their Git blobs. The reference adapter replaces only the local WPT harness/report includes, embeds the unchanged common.js where needed, and applies restrictive CSP. The exact original fixture markup and assertion scripts are unchanged; scripts run only in isolated reference Chromium, with no external sites, and the one XHR reads a local data URL. The adapter captures browser-built DOM row data at the serializer call and compares it with the Zig serializer's output. It additionally drives the Zig document and fragment parser on exact WPT inputs, not reconstructed browser markup:

- **374/374 assertion-bearing subtests in eight admitted HTML serialization files** pass on the reference and the Zig serializer. One outer harness group registers nested tests, with no assertion of its own; it is reported separately. One ninth file, an unrelated Range crash test, was not run or counted.
- **68** of the 374 subtests in three files also pass end-to-end against native parser plus serializer on the exact document bytes.
- **10/10** tokenizer mode subtests in a separate original fragment WPT file pass end-to-end against Zig's contextual fragment parser plus serializer. These test the literal context end tag staying text in title, textarea, style, xmp, iframe, noembed, noframes, script, noscript, and plaintext.
- The **1,950/1,973** scoped HTML tree ledger stays separate. No remaining tree item is newly scored. Its six execution-sensitive cases require real script interleaving and active DOM/runtime facilities, not serializer or parser-mode changes.

Reproduce with absolute paths to the WPT checkout, pinned Chromium binary and built Zig oracle:

```sh
python3 -B verify.py --wpt "$WPT" --chromium "$CHROMIUM" --native "$ZIG_HTML_TREE" --out proof.json
```

## Retention and separately measured execution boundary

The prior seven inspection/fragment commands were checked across 1,973 pinned
originals; **10,277** actual prior invocations were exactly unchanged (code,
stdout, stderr), including both scripting observations. Reproduce using
`verify_legacy.py` with the v81 tree ledger for source checks, the prior WPT
blob manifest, and the exact v82 and v83 binaries.

The reviewed six genuinely execution-sensitive WPT originals were run only
against Chromium, in contained local reference documents, against the prior
exact WPT ledger. Active Chromium matches upstream on 6/6; inert Chromium
matches 0/6. Cases need real parser-time attribute/tree mutations or
synchronous/reentrant `document.write`, none of which is implemented here.
Use `execution_frontier.py` with the pinned v82 ledger and WPT blob manifest
to reproduce. No native score credit.
