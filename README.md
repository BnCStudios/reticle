# Checkpoint 50: rendered translations and signed block margins

| Suite | Verified | Pinned inventory | Score |
|---|---:|---:|---:|
| CSS WPT | 621 | 40,514 variants | 1.5328% |
| JavaScript Test262, excluding all harness self-tests | 5,384 | 53,832 standalone files | 10.0015% |

CSS adds **13 original rendered WPT variants**. Chromium passed 18/18
unchanged translation reftests; the old Zig browser passed 0/18 and the
new build passes 13/18. The same build retained all **191/191 earlier
render relations** against the previously recorded Chromium evidence.
The prior specified/computed CSSOM score is carried forward; the native
paint results are independently accounted for. CSS needs 3,431 more
verified variants to reach 10%. JavaScript and HTML were not changed.

The CSS runtime now applies bounded two-dimensional translations against
the actual border box after normal flow, so translated paint moves
without relaying out its siblings. It also preserves the strongest
positive and negative margins when adjoining block margins collapse,
including through eligible empty boxes and across the supported body
boundary. Five new authored signed-margin paint comparisons and one
unchanged control are pixel-identical to pinned Chromium; they are not
included in the WPT score. All 102 selected margin-related WPT pairs
remain unsupported by this profile on at least one side.

This is not general transform, nested containing-block, or signed
coordinate clipping support. Fractional shifts, other transform
operations and negative destinations outside the representable frame
remain explicitly unscored. The implementation adds no runtime
dependency.

Reproduce with the unchanged Test262/WPT and Chromium pins from
Checkpoint 48. Exact runner, ledger and results:
`zig-browser-compliance-v5/standards/goal-css50/`. The integrated native
styled-browser proof is Debug. The layout ReleaseSafe audit passed 26
tests and AArch64 freestanding compilation; CSS intake ReleaseSafe
passed 100 native and 10 CLI tests.
