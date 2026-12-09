# Checkpoint 68: compact cascade layer marks and unforced media

[Same ten URLs and reprovisioned replays](../visuals/checkpoint-68/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

The certified layer normalizer now keeps up to 16,384 marks in the original
64 KiB. Every original normalized rule offset and ranking is retained;
overflow rejects transactionally, and the bound on rules actually examined
by the proof stays 4,096. Named-layer and compiled cascade bounds are unchanged.

The static environment exposes the real unforced palette. It evaluates
`forced-colors` without claiming active forced-color paint or complete
`matchMedia` behavior. 22 authored paired paint checks informed this change;
partial original WPT evidence is not counted.

No CSS variants gained or lost. 154 ReleaseSafe intake tests passed.
Renderer SHA-256 `003b29814974f0034b0ad2c4806aa016b88d6c824573250e2f5a5e121e58763c`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css68/release-css-progress.json)
