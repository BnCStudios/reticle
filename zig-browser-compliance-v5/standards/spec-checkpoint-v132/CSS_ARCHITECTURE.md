# Browser2dot0 CSS sustainability audit, v132

## Findings in priority order

1. **Value recognition has diverged, already observable.** In zig-browser-style/src/cascade.zig, putLonghand's gap arm (~5163) accepts only gapLength. That helper (~3708) parses literal lengths; resolveDeferred's gap branch tracks a shorthand winner and calls computedGapComponent (~3715/4730) which uses typed calc after var substitution. Exact native diagnostic: direct gap:calc(2px * 3) refuses with UnsupportedValue, but equivalent --u:2px;gap:calc(var(--u) * 3) computes 6px on both axes. Pinned Chromium gives 6px in specified computed properties and actual layout for both. This is an architecture-caused correctness defect, not merely duplicated formatting. CSSOM has its own emitter-oriented LengthContext/parse-resolve entry points (cssom_values.zig ~7440,7682); promoting those results directly to layout would confuse specified, computed, and used values.

2. **One stylesheet, several interpretations.** zig-browser-css-intake/src/certified.zig ~233–352 scans raw bands, applies several byte/selector proofs and sometimes reconstructs a retained branch. At ~386–410 it calls cascade.parseInto for a single rule, then chooses raw shape-specific proofs on certain errors (UnsupportedSelector / SelectorLimit). At ~430–463 compact/projection re-admits bytes in place. The intake asks cascade to compile that admitted source again at intake.zig ~5823, carrying adjusted source offsets separately. The helpers exposed by cascade.zig ~1899–2159 and ~2738–2788 are individually conservative, generally grammar shapes rather than URL exceptions. But appending an exception couples work to normalized spelling, check order and which error happens to surface first.

3. **Fact provenance is real but implicit, repeated and brittle.** selector_reach.zig:13–60 combines source-bound pointer/press/focus facts, stock UA part/metadata facts, DOM callbacks, ancestry and optional flags in one Index. certified.zig:475–485 recomputes absence with multiple individual witnesses removed to reconstruct receipt dependencies after the decision. The direct hover paths (~278–302) have bespoke receipt bookkeeping. This is a real safety guard today; replacing it with a generic “inactive” flag loses information. An optional rule dependency index should distinguish source bytes, DOM version, input state, viewport/media, quirks and normal/focus input.

4. **Preserve semantics that friendly catch-alls would break.** Top-level invalid selector lists are not the same as unreachable recognized selectors. Forgiving logical lists keep their own validity and specificity rules: if an impossible ID branch contributes max specificity to :is(#never, .live), do not discard its rank while retaining .live. :not() is not a positive anchor, and :has() requires actual descendant/sibling witness direction. The existing guards are usually carefully conservative and tests cover live counterexamples; wholesale deleting them or treating UnsupportedSelector as CSS-invalid would be a regression. Preserve source rule/branch identity through kind/layer and generated pseudo targets.

## Three paths

A. **Contain what exists.** Centralize error- and basis-mapping for typed numeric evaluations; wrap remaining rule/shape gates in typed adapters, include supported shape and why-not reason in their fixtures; require both direct and substituted declaration tests. Cheapest path and safe now. It does not remove the duplicated selector grammar or make future exception count shrink.

B. **One parse, multiple consumers.** Introduce a selector token stream/IR that records validity and token spans, includes bounded structural nodes, and preserves recognized-but-unimplemented constructs as bounded opaque nodes. Derive a necessary-condition proof from that IR and pass the same parsed rules to matching/cascade/diagnostics (or keep old output bytes in a shadow phase). Introduce property descriptors for specified validation, computed dependencies, used-value handoff and CSSOM serialization with shared kernels. Do not change rendering authority in this phase; compare legacy/IR decisions and rule identities side by side. Costs more engineering, gives robust coverage, and preserves debugging clarity.

C. **Move 37: keep refusals in the cascade as named obligations, rather than stripping rules.** Build B's immutable IR, then preserve unsupported declarations and selectors as provenance-carrying obligations in the rule program. A certified static render can proceed only if the independent reachability engine proves every unsupported obligation irrelevant to the exact frame, or the property pipeline actually implements it. A successful proof returns a specific certificate of assumptions and its subject, not a lossy rewritten selector string. Use direct branch truth obligations (conjunction has any necessary condition false, disjunction needs every viable branch proved false) while maintaining full parse-time specificity/validity. Live interaction invalidates only certificates that mention changed input/DOM/viewport facts; stale certificates keep old frame or refuse, rather than reusing a static projection. This reframes refusals as a reusable capability inventory, preserving future interaction support instead of removing rules prematurely. Use existing limits plus explicit complexity limits; retaining everything requires lazy bounded compilation or compact handles, never raw quadratic enumeration. No unrestricted assumptions for CSSOM or WPT.

## Recommendation and integration

Land A's narrow safe extraction now. Design toward C with the parser from B, but retire existing proof paths only incrementally: shadow canonical IR/legacy side-by-side on unchanged public captures and selector holdouts, require exact admitted/absent/invalid/failure class, layer/source trace and live specificity artifacts, upgrade proof units first, then remove old shape recognizers on a per-family basis. For declaration ownership, choose gap as pilot, expose the specified and deferred forms to one typed grammar and maintain property-specific invalid-at-computed-value/reset behavior. Gate WPT credit on actual cross-phase and Chromium end-to-end evidence and keep site comparisons separate. Acceptance markers: prior frozen frames byte-identical; paired valid/invalid/opaque tests; a hover/focus mutation invalidates only dependent certificates with deterministic fail-closed behavior; no selector growth, proof memory/fuel, allocation or crawl regression beyond measured explicit budgets. Tests: negative anchors through :not/:has(), specificity retained through :is(), invalid selectors clearly separated from unsupported, and source/rule offsets independently audited.

## Changes in this checkpoint

The shared length/percentage evaluator now handles parsing errors and dependency
bases for gaps, spacing and box sizes. The caller still owns syntax rejection,
percentage admission, clamping, bounds and fractional used values. This cleanup
does not count the direct/deferred gap difference as fixed.

The snapshot host now provides a source-hash-bound observation with distinct
pointer, focus, press, document and timing facts. CSS projection requests an
explicit fact, not a general “quiet” bit. The intake verifies the hash before
using any observation; a focused unit verifies an outside pointer cannot
authorize focus, press or transition projection. Stock input host presence is
checked separately. The integrated gate reran 753 tests, 2,067 old outputs and
the original ten-page batch.

The selector IR is a proposed migration, not yet the production path. Shadow
testing must compare rule identity, validity, specificity, reachability and
output, not just counts. Broadening CSS support remains the goal; proof of
irrelevance is only how an explicitly constrained frame can be certified
without claiming a missing feature is implemented.
