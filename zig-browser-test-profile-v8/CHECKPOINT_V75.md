# Checkpoint 75: pinned invalid author-selector handling

[Same ten URLs and native comparisons](../visuals/checkpoint-75/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

The certified stock Chromium selector profile discards an entire
unforgiving rule if the depth-aware scanner proves the exact unsupported
outer pseudo token. It does not reinterpret an attribute string, longer
or escaped name, or a member of a forgiving selector list. The scoped
portable path retains its previous refusal.

All 2,467 original CSS passes replayed; authored controls did not add
WPT credit. Native ReleaseSafe CSS intake 170/170. Renderer SHA-256
`e51bb4cf5e03faacc1a242d6b9dd748fb17ea9d8fd04c551d6220481cb6dd138`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css75/release-css-progress.json)
