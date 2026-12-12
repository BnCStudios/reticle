# Closed parent-relative fixture route

`trace-owned-parent-journey` compares the exact schema-2 authored inline and listener-only documents against pinned Chromium through the shipped `--local-journey` executable. Add the initial inline pin, both static route/document/stylesheet pins, and this separate host-supplied edge:

```
--owned-parent-edge /docs/nested/alternate.html ../next.html /docs/next.html
```

The engine verifies one parent segment and an otherwise ordinary relative path, derives a canonical path, and requires that it equal the host-supplied target. Both source and target must already belong to the same finite trusted roster. Only static pinned sources can use the edge. The original pinned source and its raw authored attribute are unchanged in style/paint and in the published actions. The internal visible-action table passes only the canonical target to ordinary navigation. Digest admission, current action/revision/hit validation, failure atomicity, and literal loopback transport are unchanged; raw dot segments are still refused by ordinary navigation and transport. No permission is inferred from a page or script.

Both exact fixtures compare initial action, dispatch to the nested page, restore Back and Forward, activate the separately pinned parent-relative link, restore Back and Forward again, and compare every path, visible action label/raw href/geometry/color and the full request sequence. They also require no extra request/commit for mismatching raw href, no I/O for unpinned targets, wrong canonical target, or trying to grant the edge to an inline-script source, and the original safe refusal with no opt-in edge. This is one bounded test profile, not general URL, document, or history compliance. Without the separate [classic-script resource](OWNED_CLASSIC_SCRIPT.md), external scripts remain unsupported.
