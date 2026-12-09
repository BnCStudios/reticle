# Move 37: make full stylesheets usable without bluffing the frame

Source: [Move 37 workflow](https://github.com/DannyMac180/skills/blob/main/move-37/SKILL.md).
The immediate keyframes grammar and rule-boundary fixes were direct moves;
this decision is about the next architecture, not the source of a screenshot.

## Outcome and evidence

The same frozen Bootstrap bytes must drive a correct, native Zig frame
and agent-facing target geometry. A real result needs the full original
stylesheet, not a similar template or a successful paint from selectively
edited inputs. The first faithful desktop checkpoint should compare the
header, sidebar, table, and visible SVG icons to pinned Chromium; the
767→768 px responsive transition is a separately held witness.

The primary sheet has ~2,550 ordinary rules (exact raw structural census
2,553, separate Chromium CSSOM count 2,543). The first valid rule contains
117 custom properties against eight admitted declarations per rule today;
there are 94 raw rules with more than eight. The existing 32-rule Program
already measures 79,128 bytes with fixed storage; the fixed Rule records
alone would be about 3 MB if simply repeated for the current sheet. The
render path also lacks nested flex, a proper table flow, and inline SVG
paint. Solving just the rule cap will not render the page.

## Hidden assumptions and excluded shortcuts

* Parsing a complete stylesheet need not mean evaluating every value for
  every node, but selector order, specificity and inheritance cannot be lost.
* This is a native Zig result. Chromium is the independent comparator,
  not a renderer or style service under the engine.
* Bound resources and diagnosis independently from what can be certified
  about a committed frame.

Banned choices: crank up every fixed array; whitelist Bootstrap classes;
strip unsupported declarations until the site draws; embed Chromium or use
its computed styles as native output.

## Five-axis adversarial search

1. **Binding time:** freeze a generic source-order index per verified sheet
   at navigation, not per frame or per node. Keep as a useful building
   block, not the novelty; it does not solve value coverage by itself.
2. **Representation:** use packed, borrowed source spans and arena slices
   rather than inline fixed arrays on every rule. This is the direct move,
   not a novelty. It removes unrelated stack/memory growth.
3. **Agency:** make each box pull the winners it needs. Rejected by itself:
   inherited and cross-node context can make local props insufficient.
4. **Contract:** separate the scripts-off native frame from the dynamic
   chart. Keep as a test lane, reject as the architecture: it still must
   lay out responsive content and visible icons faithfully.
5. **Cross-domain:** use a compiler-style proof of what can affect emitted
   paint and action geometry. Keep only if unknown winning or potentially
   matching rules cannot be mistaken for known effects. First spike can
   use strict over-approximation: false refusal is safer than false parity.

## Three moves

1. **Direct: packed native cascade.** Parse each verified sheet once into
   arena-allocated rule/selector/declaration spans. Start with a roster
   able to hold the actual 117 root declarations, then selector/value
   expansion, then the layout landmarks. This is the easiest route to
   debug; its risk is that every unsupported property or selector can stop
   a real page even if irrelevant. Cheap test: admit the exact 117-entry
   root rule and resolve a selected inherited variable without changing
   source order or blowing the 1 MiB stack.
2. **Upstream: lazy custom-property graph.** Separate stylesheet syntax
   storage from per-element variable resolution; resolve only referenced
   winners, with correct inheritance, fallback, and cycles. This rejects
   the assumption that every custom value should expand on every node.
   It gets through the real first rule and reduces work even on pages
   with thousands of unused variables, but by itself won't solve selector
   or layout support. Cheap test: verify nested inherited values across
   117 root definitions and one deliberately cyclic dependency against
   Chromium.
3. **Move 37: certify the native frame.** Stage 1 indexes the exact source
   and preserves unsupported rule/value spans rather than deleting them.
   Stage 2 runs normal-selector candidate matching and cascade for known
   dependencies; unsupported selectors get conservative candidate scope.
   Stage 3 evaluates feature coverage on the visible paint/interaction
   dependency closure (including geometry ancestors), with a receipt
   listing the source rules that made a frame uncertifiable. Stage 4
   compares real landmark geometry and pixels independently against
   Chromium. This breaks the assumption that all ~2,550 rules need their
   values implemented to render one truthful state. Its sharpest failure
   is underestimating an unsupported rule's reach; conservative fallback
   has to refuse a frame, not guess. First test: a mixed stylesheet with a
   valid 117-entry root and an unsupported declaration that is provably
   irrelevant, then move it onto a visible winner and require the receipt
   to block the frame.

**Recommendation:** choose Move 37, using packed spans and the exact
117-variable gate as the first step. It lets the AI and the human see
*why* a frame is safe to trust without outsourcing any computed style or
pretending Bootstrap-specific waivers equal general CSS support. No new
architecture is selected or implemented by this note.
