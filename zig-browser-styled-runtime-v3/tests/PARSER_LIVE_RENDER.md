# Initial styled frame after native parser-time DOM edits

```sh
zig-styled-browser snapshot --certify-static --standards-body-flow \
  --recover-static-html --parser-live-dom --viewport 160 90 < input.html
```

This option supplies the native single-classic-inline-script DOM host to
the existing HTML parser. The continued parse and source-backed stylesheet
intake use that same live tree. The browser does not serialize the DOM into
HTML or parse a reconstructed document. The certificate uses the exact
original input SHA-256, distinct `live-parser-inline-dom` scope, and the
styles still present in the connected DOM after the script. A rewritten
attribute never acquires an authored value location. Selector ancestry and
adjacency include real non-rendered script elements; late nodes see live
structural changes.

The option is limited to local UTF-8 HTML on stdin, standards mode, a
64 KiB input budget and exactly one executed classic inline script. It has
no transport, remote resources, events, navigation, write insertion, retained
JS realm, or action dispatch. Initially, the script may query and read DOM
attributes, edit id/class/role/data/ARIA, and remove eligible nodes. Resource
and root mutation, active external JS, a second realm, unsupported source or
CSS/layout, and CSS making opaque metadata visibly render all refuse before
any snapshot bytes appear. Normal builds remain scripts-off unless an
existing explicit scripting profile is selected.

Verification needs the installed executable and pinned Chrome Headless Shell
158.0.8127.107:
```sh
python3 zig-browser-styled-runtime-v3/tests/parser_live_render.py \
  --native zig-browser-styled-runtime-v3/zig-out/bin/zig-styled-browser \
  --chromium /path/to/chrome-headless-shell --output live-render.json
```

Supply `--retention-baseline /path/to/prior/zig-styled-browser` to check
byte-for-byte default frames from the same inputs.

Cross-check the existing `inspect_document.py` against the same installed
executable and pinned WPT source for its six unchanged, active tree tests.
The different quirks/tree-root/write cases are not passed off as styled
paint. The three styled fixtures exercise real reflected attributes,
removal changing sibling topology, and removing a stylesheet before the
cascade is built. One includes private synthetic HTML and JS sentinel
strings that must not appear in the returned frame or diagnostics. Their untouched HTML is navigated independently in
Chromium, offline with exact script hash authorization. All RGB pixels are
compared; these author controls do not add a standards result or a website.
