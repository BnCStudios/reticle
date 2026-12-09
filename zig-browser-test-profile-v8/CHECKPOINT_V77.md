# Checkpoint 77: receiver brands, broader HTML verification, and date-input hosts

[Same ten URLs and exact replay receipts](../visuals/checkpoint-77/README.md).

| Pinned suite | Verified | Change |
| --- | ---: | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) | +0 |
| JavaScript Test262 standalone files | 7,113 / 53,832 (13.21%) | +10 |
| WPT inert HTML tree records | 1,933 / 1,973 (97.97%) | +75 |

Native `Object.prototype.toString` now reports the supported real receiver
brands via its intrinsic behavior. Ten unchanged standalone originals pass
in both required modes, and all 7,103 historical files retained. The other
31 family files were not credited. This does not implement all override or
exotic/Symbol metadata cases and is not a Web API score.

The same HTML parser was independently measured on safe resource-free
legacy HTML, literal qualified names and doctypes, closed text contexts
and recovery cases. It added 75 previously unverified passes without an
HTML parser change. The 40 remaining records are uncredited: 17 Chromium
versus upstream reference splits, 14 scripting-on inputs, and nine
outside the bounded offline parser profile. This is not full HTML parity.

The closed immutable proof for unsupported date-input pseudo selectors
advances the held URL only with no eligible host. Live/ambiguous cases
still refuse. CSS intake ReleaseSafe 175/175; all 2,467 original CSS
variants reverified. Renderer SHA-256
`52547bff2584fa497ccd67f5e235bb0b875e6b35aa592393ee183b351df912da`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css77/release-css-progress.json) ·
[JS ledger](../zig-browser-compliance-v5/standards/goal-js77/release-js-progress.json) ·
[HTML ledger](../zig-browser-compliance-v5/standards/goal-html77/release-html-v77.json).
