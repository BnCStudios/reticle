# Text state in bounded HTML encoding prescan

The native byte decoder now enters the tokenizer's existing HTML text states
while scanning for a charset declaration. A tag-shaped string inside a title,
textarea, style, script data block or other text element no longer selects the
encoding for the rest of the document. The ordinary parser and detached
fragment parser share the same text-state selector; they still control when
to enter that state. The cheap prefix probe remains speculative and does
not run the tree builder, attach resources, execute code, restart decoding,
expand the 1024-byte cap, or change BOM/transport priority. Attribute
extraction and label lookup are unchanged.

Reproduce from repository root with Zig 0.17.1, Python with Playwright,
Chrome Headless Shell 158.0.8127.107, and an unchanged WPT checkout at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/charset_prescan_oracle.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --wpt "$WPT" --out charset-result.json
```

The standalone native byte CLI invokes the same decodeDocument entrypoint used
by the styled loader. The Chrome oracle navigates one locally intercepted
document route with scripts disabled and all other requests blocked. It
compares the claimed encoding and, where present, the actual non-ASCII text in
the authored marker; it does not compare WPT CSS rendering or run their test
scripts. Pass `--baseline` to reproduce the before-after count.

All 173 enrolled comparisons match pinned Chromium: 13 unchanged WPT
original byte-stream/meta files (with recorded headers), 160 authored
cases, 152 exact visible marker values. 79 previously disagreed. Four
late-meta cases and two raw-attribute label cases remain distinct, unchanged
differences; they are not counted as passes. All 1,956 previously credited
tree-route outputs retained byte identity. No new WPT credit.

[Chromium source: HTML meta parser](https://chromium.googlesource.com/chromium/src/third_party/+/refs/heads/main/blink/renderer/core/html/parser/html_meta_charset_parser.cc).
