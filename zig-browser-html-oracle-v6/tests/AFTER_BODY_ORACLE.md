# After-body and after-document-body insertion modes

Whitespace character tokens and HTML start tags are processed by the in-body
rules without changing the insertion mode. The native parser now preserves
that distinction using the existing emitted-whitespace prefix helper. Literal
or encoded whitespace does not relocate the metadata that follows; merging
attributes on the existing HTML element likewise does not imply a new body.
A subsequent nonspace token still reenters the body normally. This uses the
same tree builder, source ranges, write limits and inert host as before.

Run from repository root with Zig 0.17.1 and Python with Playwright:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/after_body_oracle.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --wpt "$WPT" --out after-body-result.json
```

`CHROME` is the pinned Linux Chrome Headless Shell 158.0.8127.107 and
`WPT` is the unchanged checkout at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. Use `--baseline` with the
pre-change binary to reproduce the before-after count. Comparisons include
element, text, namespace, attrs, parent, comments and processing-instruction
placement; they do not compare the instruction target, WPT harness execution,
or full browser behavior. Raw NUL handling is not changed.
The verifier uses offline inert Chrome for original bytes and controls, and
one closed loopback document for authored parser-write cases.

All 264 cases match Chrome (156 before), comprising 12 exact WPT originals
that still match the committed upstream trees and 252 authored cases.
All 1,956 previously credited outputs stayed byte-identical in a separate
pinned replay. No new WPT credit or render claim.

[HTML Standard: after body and after after body](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-afterbody).
