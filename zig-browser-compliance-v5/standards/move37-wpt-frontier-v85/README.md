# Move 37: baseline refusals, verified Chromium references

This measures the same 20 exact closed WPT containment pairs at 512 × 400 as the adjacent container-reftests-v85 baseline. Every unmodified test and reference is checked against its pinned Git blob and SHA256. Chromium runs scripts disabled, offline, with a deny-by-default CSP, and matches all 20 original upstream relations with meaningful nonuniform pixels. The isolated v85 candidate refuses all 20 original test documents; seven original references render and thirteen also refuse. Neither the reference-side success nor a native render of just one side earns credit.

All twenty omit the complete explicit html/head/body shell. That is not always the first gate: script-free multiple-conditions-001, display-in-container, inline-size-bfc-floats and query-style-color reach UnprovenContainerFrame, while other rows refuse unimplemented containment properties, unsupported query syntax, or separate layout features. The complete first diagnostic for each exact input is in result.json.

Two concrete next steps:

1. Prioritize the unchanged container-units-rule-cache pair. Its original reference already renders in Zig. The test sets a pair of size containers to 100 px and 200 px height through inline styles and draws 50cqh descendants. Its first refusal is the unrecognized containment property, with typed size containment and sourced block-axis witnesses still required afterward. The identical descendant rules must resolve to 50 px and 100 px under separate hosts; the cache must not use a previous host or viewport.
2. Preserve the original static DOM and stylesheet evidence when supporting implied document shells in the opt-in query path. Do not insert source wrappers as test rewrites. For multiple-conditions-001, the next known dependencies also include comma/range query grammar, inline widths, integral percent child sizing, and double-border/text rendering on both original sides. For display-in-container, size containment and nested flex remain separate gates.

No nesting/mutation support, original WPT passing credit or production change is claimed in this document.

## Reproduce

    python3 probe.py ../container-reftests-v85/baseline.json /path/to/pinned/chromium /path/to/v85-renderer /path/to/wpt /tmp/result.json
