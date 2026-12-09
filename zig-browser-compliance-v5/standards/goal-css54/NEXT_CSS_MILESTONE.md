# Next CSS checkpoint: earn the remaining original passes

Keep the denominator at 40,514. In the newly enrolled 2,606-pair
static cohort, the largest refusal families were fragmentation (792),
sizing (245), Flexbox (210), Grid (201), and multicolumn (173). These
are blocker inventories, not predictions.

1. **Measure intrinsic content before choosing layout.** Prove min-content and
   max-content in the shared text path, with both sides of the same wrap
   threshold, asymmetric padding and nested sizing. Replay original sizing,
   Grid and Flexbox variants.
2. **Reuse the measurements for auto minimums and baselines.** Align actual
   child baselines rather than assuming the container's baseline. Use the
   same used boxes for paint and actions.
3. **Resolve Grid areas for positioned children.** Explicit Grid lines and
   padding edges for auto edges must survive resize with stable action IDs,
   without letting positioned elements consume occupancy.
4. **Bind the pinned Grid stylesheet.** Use the actual bytes. The auxiliary
   census found 23 closed original pairs with Grid CSS alone and 11 with Grid
   CSS plus Ahem. Add supported declarations without altering fixtures or
   assuming author styles were irrelevant.
5. **Treat fragmentation as its own layout contract.** Start with forced
   breaks that create actual painted fragments. Replay css-break and
   css-multicol across sizes before considering a larger Move 37 decision
   about nested fragmentation and balancing.

The best next bet is shared intrinsic sizing and baseline geometry, which
unblocks more than one CSS family without optimizing for the test counter.

A lexical census of layout/style-refused originals found aspect-ratio in
171 sizing pages, and columns and column-fill in 544 and 637 fragmentation
pages respectively. These are occurrences, not uniquely attributed causes.
Use a definite-width/nonreplaced aspect-ratio slice to test the sizing
boundary; before fragmentation work check a minimal fixed-height two-column
container with a forced break. Neither result should stand in for the full
families.
