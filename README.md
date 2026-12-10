# browser2dot0: pure Zig browser engine

This branch is the experimental AI-first Zig engine. It targets Chromium’s web behavior using pinned original standards fixtures and separate archived-site replays.

**[Latest verified checkpoint: 90](zig-browser-test-profile-v8/CHECKPOINT_V90.md)**

| Scope | Verified / pinned inventory | Coverage |
|---|---:|---:|
| CSS WPT variants | 2,753 / 40,514 | 6.80% |
| JavaScript Test262 original files | 8,354 / 53,832 | 15.52% |
| HTML tree-construction cases | 1,950 / 1,973 | 98.83% |
| Archived desktop site profiles yielding a native frame | 0 / 10 | 0% |

Counts are coverage of these frozen test inventories, not claims about browser-wide parity. Authored controls are reported separately. The ten archived sites measure loading and rendering progress, not standards compliance.
