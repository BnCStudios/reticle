# Direct and substituted gap math converge

Previously, the direct declaration `gap:calc(2px * 3)` refused while the equivalent
`--u:2px;gap:calc(var(--u) * 3)` produced a six-pixel gap. Both now run through
the same Zig grammar and typed computed-value evaluator. Valid expressions
depend on the real font/viewport bases; negative results clamp to zero.

Invalid authored declarations do not get a cascade slot. If a variable wins and
only becomes invalid after substitution, the affected gap resets rather than
re-cascading. Percentage and fractional used gaps remain separate layout work.
The renderer still refuses them before publishing a frame, including explicitly
written zero percentages. No computed value is invented to make a test pass.

The pinned, offline, two-engine fixture verifies six exact geometry cases and two
explicit native refusals. Independent controls verify row and column layout and
computed CSS behavior. ReleaseSafe cascade, intake and layout: 754 units. All
2,067 pinned prior renderer outputs were byte-identical. The original ten-page
offline replay remains 1/10. No new standards credit is claimed here.

The selector follow-up proposed in the [CSS architecture audit](../spec-checkpoint-v132/CSS_ARCHITECTURE.md)
is a separate migration: preserve opaque selectors as traceable requirements in a
single parsed rule program, and compare those proofs against the legacy path
before switching the renderer.
