# Checkpoint 72: certified initial focus and deferred grid queries

[Same ten live-origin capture URLs and exact replay evidence](../visuals/checkpoint-72/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

The certified host can assert a narrowly scoped fresh scripts-off, no-input
document. The proof also rejects source that could contain autofocus,
automatic metadata navigation or nested contexts. It can then exclude an
entire selector list only when each branch directly requires focus on its
subject. Negative, nested, ancestor-only and mixed live cases are not
silently ignored. Five authored paint comparisons match Chromium and
seven unsupported controls refuse without output.

The pinned stock comparison capability uses real deferred var syntax
for the CSS grid shorthand without declaring grid rendering implemented.
All 2,467 prior original CSS results were reverified; no increase in count.
Native ReleaseSafe intake 164/164. Renderer SHA-256
`53707c91cd26bc808189ea64a20bed7d5b0303cd8ddd0acb8a4e2ef5db7e6cbf`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css72/release-css-progress.json)
