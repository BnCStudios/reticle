# Checkpoint 74: bounded author-painted button appearance

[Exact website replay URLs and button comparisons](../visuals/checkpoint-74/README.md).

| Pinned suite | Verified |
| --- | ---: |
| CSS WPT original variants | 2,467 / 40,514 (6.09%) |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) |

Prefixed and unprefixed button appearance share a real cascade slot.
The certified first-frame paint path accepts only a narrowly bounded empty
author-painted button with supported explicit geometry and symmetric edges.
It preserves the admitted hit box and disabled behavior. It does not ignore
live default native controls, unsupported text, or interactive states.
Eight authored PNG pairs match exactly, ten unsupported controls refuse,
and same-frame rollback preserves prior paint and actions.

All 2,467 original CSS passes reverified; no new original WPT credit.
Native ReleaseSafe 169 CSS intake and 161 cascade tests.
Renderer SHA-256 `578d12d053591060ee0e0eb65b23bb7f3f7922a33836850543ceb8a729766aa2`.

[CSS ledger](../zig-browser-compliance-v5/standards/goal-css74/release-css-progress.json)
