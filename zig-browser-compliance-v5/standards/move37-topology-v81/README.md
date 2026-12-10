# Move 37: transactional no-resize container rebinding

This lab extends the bounded v78 Worklist. It stages changes to a container's
name, containment, writing mode and independently measured principal box and
commits ownership and resize subscriptions only after all affected results are
proved. Parent topology and the rule roster are frozen. Declining proofs,
stale revisions and duplicate edits leave prior states, subscriptions and
revision intact.

The authored fixed-size fixture checks outer → inner → no eligible ancestor →
outer, including two rules that must stay unknown under negation when no
container qualifies. An independent sibling is untouched; exactly two of three
query edges are evaluated per topology edit and audited against a fresh full
rebuild. A separate writing-mode-only fixture keeps its physical 500×300 box
and verifies that a later height change dirties the inline query, not the
width query. A no-op evaluates zero queries.

Reproduce with:

```sh
bash reproduce.sh /absolute/path/to/zig-0.17.1
```

Fixture geometry is supplied by the lab and is not laid out by the shipping
renderer. The worklist still scans bounded edges, makes a staged copy and
rebuilds reverse links when affected; these are not performance measurements.
This snapshot verifies neither production session/paint integration nor any
new official WPT pass.

The separate authored paint witness joins the worklist to native cascade,
layout and hit testing. Four frames match pinned Chromium in every RGB
pixel and in the click target at fixed pointer coordinates. A faulted
transaction retains the prior frame. It is a lab, not the shipped page
renderer. To reproduce in a scratch copy of this directory from the exact
checkpoint source, run `bash build-visual.sh "$ZIG" "$REPO_ROOT"` and
`python compare-visual.py`; the script writes local object/cache and
capture files. The checked-in reference derives from an offline authored
fixture; it is not a site image or a new scored WPT case.
