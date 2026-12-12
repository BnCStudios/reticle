# Initial linefeed is scoped to the next emitted token

HTML drops at most one initial LF in `pre`, `listing`, and `textarea`.
The next emitted token owns that opportunity. In the PRE/LISTING data
state, a real comment, doctype or processing instruction consumes the
opportunity even if it doesn't appear in the projection. Missing-name
`</>` emits no token, so it must not cancel it. Literal CRLF normalization,
LF references, ignored literal NULs, and TEXTAREA's different tokenizer
state do not change. No new I/O, parser-write capability, or span model.

From the repository root, with Zig 0.17.1 and Playwright:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/initial_linefeed.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --out result.json
```

`CHROME` is pinned Linux Chrome Headless Shell 158.0.8127.107. Pass
`--baseline` with the compiled base 8fea2d5 tree CLI to reproduce the
before/after count. The harness compares exact text-node groups and sibling
placement in documents, templates, div fragments, executed parser writes
and split source-owner parser writes. Uses authored bytes only. Executing
fixtures are hosted at one controlled loopback URL; the reference fails
on any unexpected request. Other contexts are offline, unexecuted.

All 300 authored cases match Chrome; 50 previously disagreed. The 1,956
prior credited routes retained byte-identical output in a separate replay.
No new WPT credit or full-browser render claim.
