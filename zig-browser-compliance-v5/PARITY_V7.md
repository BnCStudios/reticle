# Checkpoint 07: measured Chromium parity progress in pure Zig

Reference: Chrome for Testing headless shell **158.0.8127.107**, normal sandbox
configuration, launcher SHA-256
`b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`.
The executable and optional test tools are not production dependencies.

## Results (separate scopes, not one blended percentage)

| Scope | Result | What is actually observed |
|---|---:|---|
| Same 230-case Chromium baseline | 207 → **230/230**, no regressions | All 23 measured changes are HTML-tree improvements; exact same three fixture catalogs and reference outputs. |
| Original 30 HTML fixtures | 7 → **30/30** | Element names, text, and parent indices; pure Zig candidate oracle. |
| Independently authored 40 HTML holdout | 2/40 strict baseline → **34/40 first blind run**, then **40/40** | Follow-up addressed the six revealed gaps; that final number is no longer blind. |
| New CSS box/color lane | 18 → **19/24** | Exact visible boxes and selected colors under declared viewports/reset; five differences remain (negative margin, fractional px, percentage width, ordinary flow gaps). |
| Character reference contexts | **4,488/4,492** | All 2,231 named spellings agree in both tested contexts. Four edge observations differ across three source inputs. No general tokenizer/DOM attribute claim. |
| Pinned exact Test262 slice | **3/7 → 6/7 native**, Chromium expects 7/7 | Unicode line continuations and decimal separators repaired; remaining native gap involves an assertion callback. Also 14/14 new decimal pairs. |
| Pinned WPT CSS reftest | Chromium **0 pixel differences**, native **unsupported** | Exact PNG pixels at 800×600 on Chromium; Zig rejects the test style and never submits a partial frame. Not a Zig WPT pass. |
| 500 development regressions | **457 passed, 43 known gaps** | Historical Node/XPath/native lane counts are not Chromium parity. |

HTML changes are feature-shaped: implied document structure, token recovery,
optional end tags, template/foreign text, numeric/named references and table
or form insertion behavior. The prior strict parser is unchanged and remains
available for comparisons. The browser-tree oracle is not yet used by the
main styled/scripted runtime. It does not certify HTML attribute or namespace
serialization or full browsing and input behavior.

## Standards and next dependencies

Read [SPEC_MATRIX.md](SPEC_MATRIX.md) for normative references, test groups,
and what counts as passing a scope. The exact WHATWG entity data is vendored
with the BSD incorporation license and can regenerate the Zig table
byte-for-byte. [Test262](standards/README.md) uses the original pinned test
bytes in a restricted native assertion adapter, in addition to actual
Chromium results. [Official WPT attempt](standards/OFFICIAL_WPT_V7.md):
upstream runner, matching ChromeDriver, pinned test selected; host denied
the runner's Unix socket before the test started. Separately, the custom
local screenshot runner exercised that exact authenticated WPT reftest
and its reference on real Chromium. Do not conflate those two outcomes.

Next: unify source spans/attributes and DOM tree for style/script consumers,
grow CSS layout/paint/WPT support and JS web APIs, and obtain a supported
full WPT runner context. Keep passing IDs stable, compare the pinned browser
outputs before and after, and retain unsupported or unrun rows in denominators.

Rebuild the archived source and reproduce the original 230-case report with:

    python3 -B verify_v7.py /path/to/zig-browser-checkpoint-07.zip /path/to/zig /path/to/chrome-headless-shell

Supplemental reports are saved separately with their own commands and
denominators. The Chrome binary is not distributed with the archive.
