# Parser-time tree capabilities

The offline parser now exposes a separate, trusted, synchronous
`observeDocumentWithParserTree` host seam. It does not execute JavaScript,
load resources, or replace the existing `document.write` lane.
The host observes stable element handles, can look up nodes in live
document tree order, read and set unqualified attributes, remove an
element, or append an existing element to an empty document.
Template content is disconnected from document lookups. This is a
component API with 64-operation/16 KiB mutation bounds, not a general DOM.

A live attribute edit uses copy-on-write so adoption-agency reconstruction
and the Noah's Ark clause continue to use the original formatting token.
The current document element no longer doubles as the parser's open
stack root. After a table becomes a document element, text or a second
element cannot be foster-inserted into Document; an unattached table
instead uses the preceding open element for its foster insertion target.
The two mutation locations are described separately by WHATWG HTML’s
adjusted insertion location and DOM’s pre-insertion validity.

The proof executes the same HTML with actual compatibility JavaScript in
pinned Chromium and with equivalent native capability calls in Zig.
It matches 22 authored controls and all four outstanding exact original
trees, while using no fixture-specific production logic.
The four originals are explicitly **unscored** because only Chromium
executes their JavaScript. A native VM bridge must model host object
handles and their member call/assignment semantics before taking credit.
All 1,952 prior scored exact native outputs remain byte-identical
and four native refusal controls return no partial tree.

Run `tests/parser_tree_host.py --browser CHROME --native NATIVE_HARNESS
--wpt WPT_DATA --git WPT_GIT --out PROOF`, with the compliance standards
folder on PYTHONPATH. Build the native harness with the `browser_tree`
and `dom` Zig module mappings. `tests/parser_host_retention.py` replays
the compressed v91 ledger against baseline and candidate CLI binaries.
