# Screen media and certified conditional rules

The Zig renderer now evaluates nested media conditions and whole-query negation
without turning an indeterminate condition into a positive match. A syntactically
invalid branch can fail independently in a certified stylesheet query list.
The standalone media-attribute API retains conservative refusal for unsupported
grammar. Queries are evaluated in the browser's deterministic screen profile:
initial 16px font size, virtual display dimensions derived from the viewport,
one device pixel per CSS pixel and an 8-bit sRGB surface. These are not inferred
physical display properties.

- Range features support viewport lengths, aspect ratios, resolution and
  color precision. Typed arithmetic works over bounded length, resolution and
  scalar values. Absolute length units, scientific numeric tokens, ratio
  operands, and single-dimensional `calc()` / `sign()` are resolved before
  comparison. Unknown device/font context and unsupported derived dimensions
  do not silently become zero.
- Certified `@supports` uses declaration evidence with three outcomes:
  supported, rejected by known grammar, or unproven. A renderer gap is not
  a known syntax rejection and cannot make a negation pass. A definite `or`
  or `and` result can still be resolved with an unproven operand. A malformed
  conditional prelude can be skipped inside its bounded rule; an unrecognized
  future general-enclosed function is distinct from an implemented CSS feature
  whose syntax evidence is not available.
- The existing fixed-scroll proof still refuses a combined feature-query
  projection. General `selector()` and advertised font-feature queries stay
  unproven for static certification, as do full range/relative-unit coverage,
  container queries and author-supplied device characteristics.

The CSS score uses original pinned WPT pairs and the independent Chromium
runner. The 27 authored full-frame checks and 3 atomic refusal controls
run independently; they never enter the WPT ledger.

    python conditional-controls.py --renderer "$RENDERER" --chromium "$CHROME" --output conditional-controls.json

Primary specs: [Media Queries Level 5](https://www.w3.org/TR/mediaqueries-5/),
[CSS Conditional Rules](https://www.w3.org/TR/css-conditional-3/) and
[CSS Syntax](https://www.w3.org/TR/css-syntax-3/).
