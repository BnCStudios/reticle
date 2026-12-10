# Checkpoint 89: exterior shadows, flex sizing, and positioned descendants

Baseline: checkpoint 88. Production remains pure Zig. Comparisons use pinned Chromium Headless Shell 158.0.8127.107.

| Scope | Verified / full pinned inventory | Coverage | Change |
|---|---:|---:|---:|
| CSS WPT variants | 2,753 / 40,514 | **6.80%** | **+26** |
| Test262 originals | 8,354 / 53,832 | 15.52% | Carried, not rescored |
| HTML tree construction | 1,950 / 1,973 | 98.83% | Carried, not rescored |
| Original sites with meaningful native frames | 0 / 10 | 0% | Unchanged |

The 10% CSS checkpoint is 4,052 verified variants; 1,299 remain. Partial groups and authored fixtures do not count as upstream passes.

- **Eight flex sizing and seven positioning originals.** Preferred aspect ratio transfers definite cross dimensions for the supported flex tracks. Absolute descendants can reach the actual viewport containing block through proved wrappers. The containing block and hypothetical static position are separate. [Sizing](../zig-browser-compliance-v5/standards/aspect-ratio-v89/) · [Positioning](../zig-browser-compliance-v5/standards/absolute-position-v89/)
- **Two border originals and one existing Grid confirmation.** Straight double and neutral bevel borders paint independently; bevel corner antialiasing is not fully matched. [Borders](../zig-browser-compliance-v5/standards/border-paint-v89/) · [Exact roster](../zig-browser-compliance-v5/standards/goal-css89/)
- **Eight whole CSSOM originals.** Position axes now have independent values and the computed list uses the actual image layers. Three originals required native changes and five were newly verified. This typed adapter does not claim end-to-end DOM bindings. [CSSOM](../zig-browser-compliance-v5/standards/cssom-background-v89/)
- **Native exterior shadow.** Bounded rectangular black blur uses the stock analytic and discrete paths with actual alpha compositing. The integrated build matched 28 complete authored Chromium renders and refused the 11 unsupported controls atomically. No independent original shadow WPT credit. [Shadow](../zig-browser-compliance-v5/standards/exterior-shadow-v89/)

The unchanged [Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) desktop capture clears its real translucent header shadow. It stops at the sticky flex navbar, whose fractional child must keep correct flow, stacking, and hit testing. The separate mobile first frame still stops at a stylesheet rule. The unchanged [www.mozilla.org/en-US/](https://www.mozilla.org/en-US/) archive and five captured stylesheets advance from normalized CSS rule 37 to 97, where vendor box-sizing aliases apply to a real email input. Neither produced a complete native frame.

All 2,067 prior default outputs stayed byte-identical: 1,852 frames and 215 expected refusals. See the [integrated receipt](verification-v89.json) and [deduplicated CSS ledger](../zig-browser-compliance-v5/standards/goal-css89/release-css-all-v89.json).
