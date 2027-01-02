# reticle-html

Standalone, bounded pure-Zig 0.17.1 real-web HTML5 tokenizer, entity decoder, tree builder with error recovery, and page resource/form/accessibility extractor.

## Modules

The top of `src/root.zig` sums up the files. The main ones:

- `src/entities.zig` - Decimal, hexadecimal, Windows-1252 C1 compat, surrogate/range replacement (`U+FFFD`), all 2,125 WHATWG named character references, and the 106 legacy names allowed without a semicolon.
- `src/tokenizer.zig` - Bounded streaming tokenizer for tags and attributes, comments, processing instructions, DOCTYPE, foreign CDATA, script data, RAWTEXT, RCDATA, and plaintext. The `doctype` token carries an optional name, public and system identifiers, and a force-quirks flag. The tree exposes the initial declaration and document mode through `Document.doctype` and `Document.mode`.
- `src/tree.zig` - Arena-backed DOM tree builder with implicit `<html>`/`<head>`/`<body>`, void elements, `<p>` auto-closing on block tags, `<li>`/`<dt>`/`<dd>`/`<option>`/`<tr>`/`<td>`/`<th>` implicit closing, implicit `<tbody>` insertion, and active formatting element / adoption-agency recovery.
- `src/extract.zig` - Extracts `<base href>`, `<title>`, meta charset/viewport/description, ordered `<style>`/`<link rel="stylesheet">`, ordered `<script>` (`src`, inline, `defer`, `async`, `type`), `<img>`, `<a>`, `<form>` controls, and a compact semantic/accessibility tree (`role`, `name`, `href`, `disabled`, `checked`, `value`).
- `src/root.zig` - Public API facade (`parse`, `parseAndExtract`).

## Tree construction

The body and table rules handle customizable `select` elements. When parsing a whole `select`, the parser copies the chosen option's children into eligible `selectedcontent` elements. For a multiple select it copies each associated option in tree order when the select closes. Assigning `select.innerHTML` or changing the selection later in JavaScript does not update these copies. Form extraction skips the copies.

Copies share immutable attributes with their sources. They obey the document's node, depth and shadow depth limits. The parser bounds clone attempts by `max_nodes`, including children excluded from copying. Across the document, copies may use up to 8 MiB for tags, text, attribute names and values (`max_clone_bytes`) and 65,536 attribute slots (`max_clone_attrs`) by default. Replaced copies still count.

Exceeding a copy budget fails the load by default. With `Limits.soft_stop_clones` enabled, the parser stops copying and leaves unfinished and subsequent targets empty. The renderer enables this when it parses the live document for layout. The limits on the document itself still apply.

For SVG and MathML, `Node.attrs` preserves qualified names such as `xlink:href`. When an attribute has a namespace, `Document.namespaces.get(id)` supplies the element URI and an attribute URI slice in the same order as `Node.attrs`. An empty URI means no namespace.

The default attribute name limit is 4,096 bytes. Set `Limits.tokenizer.max_attr_name_bytes` to choose a different bound.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
zig build freestanding --summary all
```
