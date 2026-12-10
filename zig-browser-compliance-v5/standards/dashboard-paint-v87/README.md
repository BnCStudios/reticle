# Viewport-fixed blocks, absolute empty clips, and signed inset bands

Three production changes in the same first-frame renderer:
- An authored 1px out-of-flow leaf with an absolute empty clip retains its
  source selector topology, while dropping both paint and hit geometry. If it
  is directly under an action, a proved explicit `aria-label` remains the
  action name; unknown naming precedence and interactive clipped leaves refuse.
  CSS `:focus` and `:focus-within` use separately proved initial states and
  retain authored specificity. This does not claim an interactive focus engine.
- Ordinary direct-body viewport-fixed boxes are detached from flow, placed in
  the fixed scroll snapshot, and painted with their stack level. Unsupported
  roots, auto static-position inference and nested containing blocks refuse.
- Signed, zero-blur inset bands are the difference between the padding box and
  its shifted, spread-adjusted hole. Ordered bands are disjoint. Translucent
  tint still requires a proved opaque immediate backdrop.

The script-free archive of https://getbootstrap.com/docs/5.3/examples/dashboard/
passes the original linked declarations and then stops at an active inline
SVG fill rule (normalized rule 2227). No native Dashboard frame is claimed.
The separate authored check exercises exact pinned Chromium 158 and compares
whole RGB pixels. It also checks the native action label for the clipped
control and atomic refusal of out-of-scope cases. No WPT score is assigned.
