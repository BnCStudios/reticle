# Checkpoint 55: intrinsic widths, box ratios and real first baselines

**1,320 / 40,514 original CSS variants (3.26%), +56; 706 to 5%.**
The [scorecard](../zig-browser-compliance-v5/standards/goal-css55/release-css-progress.json) separates layout/paint from CSSOM, ties them to exact candidate executables, and records original bytes, MIME and pinned Chromium proof. Authored controls, unsupported cases, reference disagreements and unrun tests are not credited.

- Bounded nonreplaced blocks resolve aspect ratio from actual width, respect width and height clamps, and distinguish the content-box basis for the auto/ratio form. Content can raise the automatic minimum. Reverse and extent-dependent geometries still refuse.
- Explicit leaf intrinsic widths share real native glyph advances. Empty, fixed-basis horizontal Flexbox can use max-content sizing. Arbitrary nested intrinsic Grid or Flexbox, intrinsic ratios, and general overflow do not follow from this slice.
- Horizontal Flexbox first baselines combine real child line metrics and synthesize from the border box when a supported child has no line. A baseline group is calculated per wrapped line, not per container. Vertical and reverse-wrap requests fail closed.
- Bounded static positions for root absolute boxes are based on an actual hypothetical normal-flow prefix. They do not move the original in-flow siblings. The recovered HTML profile can use the same pinned Ahem assets as XHTML but still cannot choose arbitrary stylesheets or host paths.
- CSSOM syntax and serialization coverage increased independently. These checks do not establish layout or paint support for those properties.

The pinned oracle is Chromium Headless Shell 158.0.8127.107, with the normal sandbox. No new production dependency. HTML-tree and JavaScript language scores are unchanged; general Web API compliance is not claimed.
