# CSSOM numeric objects and offset shorthand, checkpoint 92

A bounded native CSS Typed OM module now owns unit values, mutation,
factory spelling, lowercase unit serialization, compatible absolute-unit
conversions, signed dimensional exponent maps, percentage hints, typed
sum/product/negation/inversion/min/max/clamp nodes, and structural equality.
Arithmetic shortcuts apply only to representable primitive values; shared
expression trees use interaction-free, bounded equality. Numeric objects
returned from parsed CSS and inline declaration blocks are snapshots. This
module is exported as `cssom_typed_numeric` by the style package. It is
not yet exposed as WebIDL in the page JS runtime; no worker exposure,
full typed style map, math serialization or rendering is claimed.

The native declaration block also expands motion `offset` into position,
path, distance, rotation, and anchor slots with real defaults. All five
longhands are independently readable, mutable, and removable. The
shorthand serializer recomposes the values only after checking that
reparsing preserves every part. No motion layout or paint is claimed.

## Original and authored evidence

- 11 complete original Typed OM variants passed independently in the
  native module and pinned Chromium (166 testharness groups). Six are
  original HTML files. Five are `.any.js` window variants, served by an
  exact reconstruction of the same pinned WPT `AnyHtmlHandler` template
  and unchanged original JavaScript. Their worker variants are not
  credited.
- One complete original motion shorthand fixture passed in both engines
  (18 groups). Both probes use real native objects and associated
  production style primitives, not emitted expectation tables.
- All 30 checkpoint 91 shorthand originals retained with pinned Chromium
  reruns; all 581 previously credited specified originals retained
  byte-identical results (5,710 native observations).
- 26 authored Chromium conversion, mutation and serialization holdouts
  independently passed; they add no WPT credit.

The exact runners verify the pinned inventory, prior distinct IDs, original
Git objects, Chromium identity, every named group, and allowed request
coverage. The 12 IDs are distinct and absent from the sealed v91 ledger.
- 224 Zig ReleaseSafe tests passed on the final source.
