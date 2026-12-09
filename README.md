# Checkpoint 46: CSS progress, 191 verified variants

The combined browser verifies **191 of 40,514 pinned CSS WPT variants
(0.4714%)**. That is **53 new exact pairs**: 52 CSS Color and one Flexbox,
with **all 138 previously verified pairs retained**. This is an
intermediate result, not the requested 1.5% checkpoint. There are
**417 more** verified passes to reach 608. The score does not include
authored controls, unsupported inputs, unrun tests, or timeouts.

The WPT pin is `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
The paired Chromium reference stays Headless Shell 158.0.8127.107.
The scored native runtime is a Debug self-hosted Zig build, SHA-256
`388052487966d5102a09879431ef8c91202f8a36c8b0e6fcce04a1555aa8a39b`.
The complete deduplicated ledger and exact source/reference identity
proofs are under `zig-browser-compliance-v5/standards/goal-css45/`.
The JavaScript score remains **3,621 / 53,832 (6.7265%)**; no JS
implementation changed in this CSS checkpoint.

## Native changes

- In-gamut modern color parsing and conversion, including Lab, LCH,
  OKLab, OKLCH and supported RGB spaces. The final combined engine
  reproduced 52 unchanged WPT CSS Color test/reference relations
  with fresh Chromium.
- Flex basis, grow/shrink, order, reverse directions, wrapping and
  alignment. Eight authored geometric comparisons matched Chromium;
  only the original `flex-order.html` recovery adds to the WPT score.
- Sibling combinators, structural child/type selectors, and a bounded
  set of compound-selector alternatives. Bounded physical positioning
  and z-index are supported in the checked static scope.
- Opt-in, source-bound standards-mode HTML recovery removes several
  strict-parser failures without modifying the original page. The
  667-pair markup cohort gained 34 successfully emitted sides, but no
  new complete verified relation, so it adds zero to the score.

The combined scored build passed all 37 styled-runtime CLI tests and
all three loopback journeys. Inherited unsupported styles, general
CSSOM, multi-line fragmentation, resource-bearing
documents, and more complex layout are not implied by this checkpoint.
The next goal is still at least 608 original CSS WPT variants; broader
real CSSOM, typed style values, and complete layout semantics are
needed instead of expanding the count by testing altered fixtures.
