# v84 HTML byte-stream ingestion in Zig

The HTML oracle can now observe a document from bounded byte input without first
requiring valid UTF-8 from the caller. The product parser's existing string API
does not change. Transport precedence for this offline mode is BOM, valid
transport label, first bounded meta declaration, then an explicit fallback.
UTF-8 and both UTF-16 byte orders support well-formed, replacement and fatal
paths. The Encoding Standard single-byte repertoires and label aliases are
compiled from official source tables, including ISO-8859-8-I and x-user-defined.
Recognized encodings for which a decoder is absent fail explicitly rather than
silently reading as a different encoding.

```sh
zig-html-tree charset-label ACCEPTED_LABEL
zig-html-tree charset-decode LABEL <strip|keep> <replace|fatal> < input.bytes
zig-html-tree snapshot-html-bytes <transport-charset|-> FALLBACK <disabled|enabled> < input.bytes
```

`enabled` is only an inert parser scripting flag. No JS runtime, resource
requests, HTTP header parsing, parser-time reload/restart, parent-frame charset
inheritance, streaming TextDecoder, or multibyte East Asian decoders are part
of this change. The input and decoded buffers retain the existing byte ceilings.
See `PARSER_SCRIPT_BOUNDARY.md` for the separate proposal to bridge active script
checkpoints without changing current defaults.

## Independent checks

- **7,609/7,613 (99.95%)** original assertion-bearing observations across the 15
  specified WPT window Encoding profiles. This covers 7,168/7,168 original
  per-byte fatal cases (all eight variants), 168/168 single-byte alias+mapping
  cases, 222/222 label normalization cases, and 51/55 other Unicode/BOM/fatal
  cases. The two JS API property-only tests, one streaming test and one mixed
  Big5 test are excluded from native credit, reported within the denominator.
  Stock Chromium passed every reference assertion. The native measurement
  exercises pure Zig codec operations, not a JS WebIDL constructor, XHR, workers,
  or the entire WPT Encoding family. The original assertions run only in isolated
  Chromium; the adapter observes their exact byte operations and then drives Zig.
- **11/11** reviewed original HTML input-byte-stream documents were served
  unchanged to pinned Chromium, with original content-type and linked stylesheet
  bytes. Chromium passed the original width assertions. The native entrypoint
  consumed the exact HTML bytes and transport charset; it matched selected
  encoding, DOM class values, and the original stylesheet's class predicate.
  This is a byte-to-tree comparison, not a Zig CSS layout or screenshot pass.
- Existing **1,950/1,973** tree ledger is separate and unchanged. All **10,277**
  prior tree CLI invocations across 62 Git-verified WPT files were byte-identical
  against v83. Native byte decoder ReleaseSafe suite: 14/14.

Test pin: WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. Reference:
Chromium 158.0.8127.107 with executable SHA-256 pinned by the tools. The two
annotation scripts are limited harness adapters for the reviewed exact fixtures;
browser resolves no outside hosts and cannot load outside assets.

```sh
python3 -B verify_wpt.py --wpt "$WPT" --chromium "$CHROMIUM" --native "$ZIG_HTML_TREE" --out complete.json
python3 -B seal_codec.py complete.json seal.json
python3 -B html_byte_stream.py --wpt "$WPT" --chromium "$CHROMIUM" --native "$ZIG_HTML_TREE" --out html.json
python3 -B retain_tree.py --wpt "$WPT" --baseline "$V83_HTML_TREE" --native "$ZIG_HTML_TREE" --out retained.json
```

The native data source is [WHATWG Encoding at 7d2e3e0](https://github.com/whatwg/encoding/tree/7d2e3e08e11f57ba1b080390b490d53648c6f69c),
not the WPT expected outputs. Generate `byte_index.zig` from that exact checkout
with `generate_index.py checkout whatwg-encoding-git-blobs.json byte_index.zig`
and then `zig fmt byte_index.zig`. The source license is included in the oracle.
