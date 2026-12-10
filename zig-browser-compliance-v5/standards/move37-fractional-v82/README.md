# Move 37: fractional content-box feedback

This detached regression lab exercises the existing Zig dependency worklist with independently captured Chromium observations at a fixed 400 × 160 viewport. It models only a bounded 60% flex child; it does not change production CSS, DOM, or layout.

The containing row changes by 0.25 CSS px. Both used content widths round to 100 px, but the exact sizes cross a 100.25 px query threshold.

| Revision | Used CSS content width | Color / interior hit | Evaluated query edges |
| --- | ---: | --- | ---: |
| Initial | 100.1875 px | red / host | initial build |
| Increase | 100.34375 px | lime / target | 1 of 2 |
| Restore | 100.1875 px | red / host | 1 of 2 |
| No-op | 100.1875 px | red / host | 0 of 2 |

The second sequence adds a 2 px border and 4 px padding to each inline edge. The border box is 112.1875/112.34375 px, but the content widths and query behavior stay the same. Independent full audits run after every transaction; the table counts only dependency work. A deliberate 1/64-px disagreement in the final extent aborts without publishing a new frame, revision or query truth; the same revision can be retried. Previous-revision hits are rejected and the neighbor's interior hit stays stable. Only interior hits are compared; the Chromium reference also records separate fractional adjacent edge observations.

Six fresh Chromium dynamic observations matched the frozen source/oracle. Eight Zig frame hashes across two four-step sequences matched four independent static, script-free Chromium RGB captures at device scale 1. The dynamic oracle alone uses an owned script for width edits and DOM measurements. The lab does not test CSS zoom or the pinned scripted WPT size-feature-fractional.html, and grants no WPT or real-site credit.

## Reproduce

With Zig 0.17.1, the exact pinned Chromium Headless Shell 158.0.8127.107, Python 3 and Pillow (PNG decoding):

    bash build.sh /path/to/zig /tmp/cq82-repro
    python3 verify.py /path/to/chrome-headless-shell /tmp/cq82-repro > /tmp/cq82-repro/result.json
    cmp result.json /tmp/cq82-repro/result.json
    cmp native.tsv /tmp/cq82-repro/native.tsv
