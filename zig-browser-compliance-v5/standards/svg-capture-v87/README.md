# Bounded native SVG path paint and larger certified capture cascade

The first-frame renderer paints direct-body block SVGs with inline width and
height. It validates path grammar, numeric limits and command arity without
passing through markup. A local symbol use resolves checked IDs, presentation
paint, fill-rule and the default viewBox fit; a missing target still reserves
layout space, and duplicate or external IDs refuse. The fixture has no page
stylesheet capable of changing a cloned path's computed style; general inline
replaced layout, symbols with unknown CSS, animation and interactive SVG do
not enter this profile.

Thirty authored first frames exactly match pinned Chromium 158 RGB output,
including all 18 original symbol definitions from the separately held
https://getbootstrap.com/docs/5.3/examples/dashboard/ fixture, individually
placed in controlled block boxes. Ten negative entries refuse atomically.
No original WPT scores or site-frame passes are claimed.

An explicit fixed linked capture can compile the whole proved CSS program
into a larger, bounded scratch allocation. It keeps all original per-rule
syntax, matching fuel and ordinary default capacity limits. The exact archived
Dashboard now parses all active CSS and gets past the legacy aggregate selector
cap; native layout still refuses fractional used geometry with zero output.
