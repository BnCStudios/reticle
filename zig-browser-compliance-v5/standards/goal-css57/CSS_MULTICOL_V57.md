# Bounded horizontal CSS multicolumn fragmentation

Pure Zig, measured using the same text glyph advances, block constraints and
published paint data as ordinary flow. See [Multicol level 1](https://www.w3.org/TR/css-multicol-1/)
and the [CSS Fragmentation break rules](https://www.w3.org/TR/css-break-3/#breaking-rules).

- Column count and preferred width use independent cascade winners (including
  `columns` resets and variable expansion). A normal gap resolves to 1em in
  multicol and remains zero in Flex/Grid. Only exact integral inline dimensions are
  supported by the current box geometry. The actual column count can exceed the
  intended count where fixed height or explicit breaks produce overflow.
- Direct text is wrapped using the column inline size. Lines advance sequentially
  through fixed-height columns; uniform natural-height text balances across
  columns. A binding widow/orphan constraint can require Chromium's more
  general retry/relaxation algorithm, so unresolved boundaries refuse a frame.
- Ordinary direct children use the actual column containing width. The bounded
  balancing search respects forced boundaries and never extends a column simply to
  erase a forced break. Avoided boundaries remain co-located when supportable.
  A plain fixed-height descendant can produce more than one physical solid
  paint rectangle, with one logical node identity. The continuation iterator
  emits geometries in source order; `Box.rect` is its first physical rectangle,
  not a guessed union. Layout preflight verifies bounded coordinates before
  writing caller-owned output. No loaded script or new runtime dependency.
- A solid per-column rule is painted between actual adjoining columns using the
  used column context height and current/color cascade. It is not a box, an
  action, or part of author node geometry. Rules are painted before inline glyphs.
- Exact compact cascade adds a separate 16-entry ordinary-declaration cap;
  the legacy eight-entry path, selector and source bounds, and separate custom
  property cap are unchanged. Compact parsing scans twice with a fixed-size
  ordinary winner table and allocates in proportion only to retained custom
  declarations. A declaration past the old cap still must be parsed and proven.
- Negative admission: no nested multicol, spans, mixed anonymous block and
  inline children, general CSS Fragmentation or Writing Modes implementation,
  arbitrary decorated sibling continuation, overflow clipping, or integrated
  positioned-fragment composition. Links within multicol are not mapped to
  actionable enclosing rectangles. Supporting split semantic actions requires
  a separate logical ID and ordered fragment-aware paint and hit testing.

Original evidence is derived from the unchanged pinned
WPT revision `87fa1c988337be8a0629c8f78d7a89c8d29d8c32` against pinned Chromium
158.0.8127.107. The full WPT CSS ledger is the only score. The authored
`prove-columns.py` controls and the individually compared original
`multicol-fill-auto-001.xht` endpoint are visual/geometry evidence only; the
latter is not an original reftest win unless its unchanged float reference is
also proven. The owned third-column fixture carries independent color and
Chromium element rectangle assertions, so an unpainted omitted third fragment
cannot masquerade as success.
