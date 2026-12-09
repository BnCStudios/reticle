# Checkpoint 70: native table captions and stock runtime capability

[Same ten URLs and actual caption test images](../visuals/checkpoint-70/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

The narrow standalone table renderer lays out and paints empty captions above
or below the table, including inherited side selection, CSS-wide values,
and padding contributions to minimum width. It rejects unsupported visible
caption content atomically. Eleven authored comparisons match Chromium
pixel for pixel, and five controls retain refusal.

The certified stock Chromium reference profile records that the defined
experimental CSS hanging-punctuation feature is off there. It does not claim
all browsers reject the property, and it keeps other uncertain capabilities
unproved.

All 2,467 prior CSS variants replayed; no new original WPT credit. 161/161
native ReleaseSafe intake tests. Renderer SHA-256
`3116d95a58b29ec5c836d96b92e80a3d0f72501335c4f8c2cff8489c75c156d1`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css70/release-css-progress.json)
