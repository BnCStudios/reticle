# Head insertion phases classify emitted characters

Before head, in head and after head distinguish ASCII-whitespace character
tokens from other input. Previously, these phases classified the *spelling*
of a batched text token: `&Tab;` appeared to be nonspace and caused the body
to be implied too early, potentially moving following title, meta and style
elements out of the head. The parser now measures the longest original
source prefix that emits ASCII whitespace, preserves its phase-specific
placement, and reprocesses the unchanged first nonspace byte. References
produce bytes that are not fed back into the scanner. The helper is
pure, uses the existing character reference engine, and accepts no new I/O.

[HTML Standard: parsing tokens in HTML content](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inhtml)

From the repository root, use Zig 0.17.1 and Python with Playwright:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/head_character_tokens.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chrome "$CHROME" --out result.json
```

`CHROME` is the pinned Linux Chrome Headless Shell 158.0.8127.107.
Use `--baseline` with the compiled pre-change wave370 CLI to reproduce
baseline counts. The reference uses inert DOMParser, HTML fragment parsing
and real parser writes (including character references split across the
insertion boundary) with only the exact authored loopback document allowed.
Element, text, namespace, parent and attribute projections are compared.

All 242 target cases match Chromium; 117 did not before. An additional 21
literal-NUL cases still differ, separately reported; this patch does not
change their behavior or infer which reference should be authoritative.
The full 1,956 previously credited commands retain byte-identical outputs
in separate pinned-corpus replay. No standards credit or whole-site frame
is claimed.
