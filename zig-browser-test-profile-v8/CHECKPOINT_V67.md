# Checkpoint 67: linked stylesheet capacity and escaped boundaries

[Same ten website URLs, screenshots and measured blockers](../visuals/checkpoint-67/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

CSS reverified all 2,467 previously passing original variants. No score is
added for authored budget/scanner controls or website advances. This release
passed 151 CSS intake ReleaseSafe tests and 10 independent full-browser
capture-boundary controls. The final renderer is SHA-256
`820d5d2e5c4f027b6f3b7979c0d63d018636c3a2d9bf0e7530f99135e17438cb`.

The certified capture path has an explicit 1,280 KiB aggregate option, with
the normal 1 MiB total, 1 MiB per sheet, and eight-sheet cap unchanged.
Structured rule scanning preserves escaped punctuation. The pinned static
profile recognizes two demonstrably absent proprietary property spellings,
without changing how unresolved standard grammar is handled.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css67/release-css-progress.json)
