# browser2dot0: pure Zig browser engine

This branch is the experimental AI-first Zig engine. It targets Chromium’s web behavior using pinned original standards fixtures and separate archived-site replays.

**[Latest verified checkpoint: 91](zig-browser-test-profile-v8/CHECKPOINT_V91.md)**

| Scope | Verified / pinned inventory | Coverage |
|---|---:|---:|
| CSS WPT variants | 2,784 / 40,514 | 6.87% |
| JavaScript Test262 original files | 8,402 / 53,832 | 15.61% |
| HTML tree-construction cases | 1,952 / 1,973 | 98.94% |
| Archived desktop site profiles yielding a native frame | 0 / 10 | 0% |

Counts cover these frozen inventories, not browser-wide parity. Authored controls are reported separately. The ten archived sites measure loading and rendering progress, not standards compliance.
