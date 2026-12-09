# Checkpoint 76: String.raw, HTML column groups, and form-rule reach

[Same ten URLs and exact browser replays](../visuals/checkpoint-76/README.md).

| Pinned suite | Verified | Change |
| --- | ---: | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) | +0 |
| JavaScript Test262 standalone files | 7,103 / 53,832 (13.19%) | +19 |
| WPT inert HTML tree records | 1,858 / 1,973 (94.17%) | +48 |

Ordinary native `String.raw()` now handles raw array-like access,
conversion order and the needed UTF-16 cases. Exactly 19 unchanged
original files passed in all required strict/sloppy modes. All 7,084
historical JS files and 14,030 required modes retained. Eleven family
originals remain withheld, including tagged-template or Symbol gaps.
This is not a browser Web API score.

The inert HTML parser retains leading whitespace in a column group
and reprocesses the following text outside it as required. Forty-eight
additional originals verified: one causal fix and 47 newly measured
already-conforming cases. All 1,810 historical tree IDs retained; one
ordinary executable-script case excluded.

Certified immutable HTML can prove no textarea, fieldset, or legend
subject exists before excluding the corresponding rules from the static
frame. Live controls, uncertain syntax, and unresolved geometry remain
refused. No site or authored control is added to the CSS WPT count.

Native ReleaseSafe CSS intake 172/172. Renderer SHA-256
`22de76fb185859f814861cd2fdd54824b37adbcb6cfb7ae14b72469f310a246a`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css76/release-css-progress.json) ·
[JS ledger](../zig-browser-compliance-v5/standards/goal-js76/release-js-progress.json) ·
[HTML ledger](../zig-browser-compliance-v5/standards/goal-html76/release-html-v76.json).
