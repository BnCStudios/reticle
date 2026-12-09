# Bounded selector expansion

`selectors-production.patch` changes the Zig cascade and its owned DOM-index
adapter, not the upstream inputs. It adds element-adjacent/general siblings,
only-child and first/last/only-of-type, and four structural nth forms with
plain An+B formulas. Scoped compound lists gain :is/:where/:not. The argument
with greatest specificity determines :is/:not weight, while :where is zero.
The matcher refuses unimplemented complex/forgiving-list arms, `of` filters,
and unsupported attributes rather than converting them to matches. Sibling
search retains original parents, uses true element adjacency, and has an
explicit traversal limit. No mutable selector invalidation or DOM query
surface is implied.

Native authored cascade tests cover mixed chains, false adjacent matches,
unit position and negative formula handling, specificity, and invalid forms.
`selectors-controls.py` produces a separate authored browser conformance gate.
`selectors-replay.py` holds both engines accountable to the unchanged exact
WPT test/reference relationship using the frozen sealed inventory and same
viewport. It does not turn an unsupported, mismatch, or uniform raster into
a pass and reports separately any ID previously counted.
