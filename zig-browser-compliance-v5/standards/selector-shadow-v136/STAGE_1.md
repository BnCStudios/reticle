# Selector consolidation: one shadow-only stage

## Scope and splice point

This is a diagnostic, not permission to project CSS or change matching. In
zig-browser-css-intake/src/certified.zig, use the exact selector slice from
findRule immediately after source offset, layer rank and ordinal are assigned
(around 224–240). Observe outcomes on unchanged code paths; never feed the
shadow result into an existing branch. This boundary precedes the archive
escape/interaction tests (255–320), generic reach.definitelyAbsent (325),
and projections that rewrite selector text (330–387). Keep rule identity
separate from source spelling. parseInto can still reject unsupported
values/selectors or use compact admission; no declaration or matching edits.

Ranked Stage 1 families:
1. Plain positive witness: type/class/ID and exact ASCII attribute name/value
   when an actual DOM callback is available. Single compounds, explicit
   top-level strict lists; then reuse BoundedChain for existing supported
   combinators. Separate a DOM/index witness from true match. No new general
   escape or archive name decoder.
2. One logical layer: :is() and :where() over positives, recording original
   list and arm spans. Opaque or unsupported arms stay visible. No expansion,
   comma rewriting or inner argument pruning.
3. Dependent and negative holdouts, not new admissions: :not(), :has(),
   pseudo-elements, interaction state, escapes and uncertain token boundaries
   stay opaque. Tests include them explicitly; keep old facts authoritative.

## Representation and proof

Span + tag + child range (indices, no candidate allocation). Parse once,
read-only, preserve balanced token boundaries. Per strict/forgiving list
track author CSS validity separately from implementation knowledge, original
comma arms and specificity (or unknown). Unknown in Zig is not invalid CSS.
:is() uses lexicographic max specificity of its valid arms even when a
valid high-specificity arm cannot match this DOM. :where() contributes zero
but can contribute to reachability. An ordinary top-level selector list has
no aggregate specificity: keep the per-arm rank and use the greatest rank
among arms actually matching that element. An all-invalid forgiving list
can still be retained in CSSOM and match nothing; do not mark its outer
rule invalid. Do not infer rank through an opaque arm.

A bounded reason is tied to original rule identity and frozen document,
CSS source digest, profile, layer, ordinal and original offsets.
missing_positive_anchor records kind, raw name span and DOM index evidence;
all_live_arms_absent records each child proof. For a conjunction, one
required predicate being impossible is enough. For a disjunction, each
valid or potentially valid arm needs its own proof. Keep held, invalid,
may_match and proved_absent distinct. A negative selector is not a positive
anchor; descendant and sibling requirements need direction proven.
Avoid remove-one-witness replay (certified.recordAbsent, ~475) for new shadow:
record explicit dependencies. Do not substitute pointer facts for
focus/press or provenance. Bounds reached produce held, not partial proof.

## Falsifiable acceptance gate

Same immutable documents and DOM facts as production, optional trace only.
Per examined rule record both decisions, source offsets, lane, ordinal, layer
and reasons. Compare the exact old and new results on mutually covered
stage-1 families; separate shadow-held, out-of-scope and different legacy
proof phases in the report. Test with both frozen first-frame and paired
linked profiles. The browser hardware, rules, declarations and existing
production path stay unchanged.

* At least 100 original eligible rule-dispositions, including at least 20
  non-absent or (separately counted) held plus true proved_absent and may_match.
  Report coverage separately from total rules; run all 19 holdouts.
* Zero proved_absent against a live Chromium query or paint witness, zero
  validity-vs-unknown conflations in holdouts, exact targeted cascade
  specificity and source-span assertions. Other disagreements must be named
  with exact reasons/spans, never change paint, and block authority.
* Start with current 4,096-byte limit, <=16 arms, <=64 nodes, one logical
  nesting layer. Test exact bound and one-past, count holds, record peak
  bytes. Prototype limits, not promised production policy.
* All prior 2,067 outputs byte-identical and ten original site results
  unchanged with trace off and on. Re-run a missing-anchor holdout after
  injecting the required class/attribute; old proof must no longer apply
  to the new frozen DOM. No new WPT credit from shadow-only work.

## Measured reference holdouts

holdouts.py drove pinned sandboxed Chromium offline with scripts disabled.
All 19 listed cases passed for CSSOM rule retention, query result, and actual
computed competing color. An absent ID in :is(#missing,.live) still defeats the
later two-class rule; the same list within :where() loses. Holdouts distinguish
strict top list and forgiving logical lists, child/sibling direction, negation,
escape and nested specificity. Specifically CSS.supports('selector(:is(:--unimplemented-xyz,.live))')
reports false while CSSOM keeps the rule and .live matches. A support query
alone cannot decide selector validity or proof eligibility. No native shadow
code or results yet.
