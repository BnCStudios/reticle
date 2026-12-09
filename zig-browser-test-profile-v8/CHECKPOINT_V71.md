# Checkpoint 71: parent alignment and deferred backdrop queries

[Same ten URLs and real table control images](../visuals/checkpoint-71/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

The supported parent-alignment path resolves logical start and end against
the parent's direction and preserves explicit physical alignment. The
limited native standards table path distinguishes header defaults from
explicit inheritance and the prefixed value. It does not enable unsupported
RTL paint. All 12 authored captures match exactly, and four reject
unsupported cases without output.

The pinned stock CSS capability profile recognizes deferred unprefixed
backdrop-filter grammar without enabling filter paint. A matched but
unsupported backdrop declaration still refuses. All 2,467 previously
passing original CSS tests replayed. No new original WPT credit.

Native ReleaseSafe 162 intake and 160 cascade. Renderer SHA-256
`9feba31a58f7cf23aaa80297977dec7a6279a0cbc41505384e94b970af1410c3`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css71/release-css-progress.json)
