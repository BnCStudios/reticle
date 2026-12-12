# Styled HTML snapshot

Native, dependency-free HTML → CSS cascade → bounded block layout. The output
contains labels, text and box colors, document rectangles, clipped viewport
rectangles, and actionable geometry for enabled buttons. The module does not
execute scripts, activate controls, load resources or create a window.

With Zig 0.17.1 on PATH:

```sh
zig build audit --summary all
zig build audit -Doptimize=ReleaseSafe --summary all
zig build
printf '%s\n' '<style>@media screen and (min-width:640px){.panel > button{color:#102030!important;padding:3px 8px}}</style><section class=panel><button style="color:#405060">Keep</button></section>' | ./zig-out/bin/zig-css-intake snapshot
```

For stylesheet changes, the following checks run without DOM, layout or CLI
builds. Their tests also run through the normal intake audit.

- `zig build test-stylesheet-source`: `src/stylesheet_source.zig` owns linked
  byte limits, response checking, and ordered conditional imports. Its ledger
  is per document, not per callback.
- `zig build test-declaration-support`: `src/declaration_support.zig` owns
  the runtime-specific declaration evidence used for both feature queries
  and conditional imports. It does not grant rendering support.
- `zig build test-style-projection`: `src/fixed_style_projection.zig` owns
  fixed-frame declaration scanning and offset-preserving projection on scratch.

For sizing changes, `zig build test-box-sizing` exercises the computed CSS
to layout boundary with only `cascade` and `layout`. The adapter preserves
the difference between unresolved and definite sizes, and measures a
definite container block on the same box basis ordinary layout uses. It
does not select a containing box or grant a candidate layout route.

For source-tree work, `zig build test-source-attributes test-document-scope`
checks distinct source versus recovered attributes and template/noscript
projection without linking layout. These owners do not authorize resources,
extend the source parser or publish frame receipts.

For native component assembly, `zig build test-source-attachment` checks
source-parent identity against exact used bounds and physical glyph pens.
Intake can append a preflighted parcel of passive boxes and one-line runs
atomically after its owner has flowed. The producer retains responsibility
for computed CSS, text shaping, clipping, stacking, effects and actions;
partial text clips and complex materials are not certified by this lane.

For used CSS transforms, `zig build test-used-transform` checks that an
enabled identity remains distinct from `none`, and that symbolic translations
and signed axis exchanges bind to precise border boxes. The adapter does not
admit transformed containership, layers, or actions; intake keeps those checks.

For selector evidence, `zig build test-selector-topology test-linked-guard-inventory`
separates bounded selector membership and actual ancestry from the
independent linked CSS guard inventory. Both borrow indexed source and
prove only within the capture-scoped evidence supplied by their caller.

`src/intake.zig` still authorizes resources and frame-specific projections,
walks the document, records the receipt and publishes the completed frame.

For nested grids, `zig build test-nested-grid-ownership` tests the grid roster, matching source parent and
assigned-width measurement receipts, and that refusal leaves existing
coordinates untouched. Authored finite fixtures are not whole-site evidence.

Use `build(allocator, source, options: layout.Options, out: *Frame) !void`
in `src/intake.zig`. Import with module names `dom`, `cascade`, `layout`, and
`browser_font_contract`. The last is
`../zig-browser-style/src/browser_font_contract.zig`, with the same
`cascade` and `layout` modules as intake. The host font backend and intake
must share one contract module instance per build graph. It owns request,
measurement and capture callback types; it does not choose actual fonts.
Check contract defaults with `zig build test-font-contract` here and the
real backend with `zig build test-font-backend` in the styled runtime.

Current errors leave the previous frame untouched. The frame owns
the valid prefixes given by `Frame.result`; `Frame.label(id)` returns a
frame-owned view. `Frame.hit(x,y)` returns a frame-local button ID. IDs are
1-based source-tree preorder indexes, not live-form action tokens, and must
not be joined numerically to a different projection. Layout is in document
coordinates except for `Box.visible` and hit-test points. CLI output remains
`zig-css-intake/1` at 640×480. New optional paint fields augment the frame;
rendering recipients must consume them to claim paint.

## Supported fixture subset

- Well-formed HTML accepted by the bounded DOM parser. Embedded styles are
  global in source order. Inline declarations use the same cascade including
  `!important`; the ordinary style cascade operates independently per property.
- Match with actual parent chain and node attributes, CSS selector lists and
  child/descendant combinators. Supported first/last child checks count element
  siblings, including hidden siblings. Explicit `<html>` gives the correct root
  for `:root` fixtures; the DOM parser does not insert a missing one. Buttons
  reflect disabled fieldset ancestry including the first legend exception.
  Attributes are first-wins; supported ASCII references decode once. Unknown
  or non-ASCII references in attributes remain literal; unknown text entities
  cause a typed error rather than corrupting geometry.
- Style-tag `media` attributes and nested `@media` use viewport CSS pixels.
  Covers screen/all, inactive print, comma alternatives, conjunctions,
  numeric px width/height/min/max and orientation. Inclusive boundaries are
  tested. No general CSS media grammar (`not`, ranges or relative units).
- Style-controlled display and inherited text color, plus non-inherited
  background, border color and width, nonnegative pixel margins and padding,
  content/border box sizing, and bounded pixel dimensions. Only owned leaf
  block boxes are styled; nested block layout and nested differently styled
  text runs fail explicitly. Hidden ancestors cannot be overridden from below.
- Supports inherited `normal`, `nowrap`, `pre`, and `pre-wrap`; `<br>` inside
  projected blocks makes an explicit line boundary. This fixed-cell engine
  rejects forbidden overflow and preserved tabs. It is not a browser text
  shaping implementation. Disabled buttons retain box geometry without actions.

Bounds: 64 KiB document, 1024 nodes, 64 nesting levels, 2048 distinct
attributes, 16 KiB raw author CSS, 32 active rules, eight nested media groups,
1 KiB inline declarations, 256 boxes and 4096 lines. External stylesheets
are not fetched. General HTML recovery, unimplemented CSS selectors/at-rules,
form and link behavior, image layout, Unicode shaping, all CSS display modes,
positioning, flex/grid and browser-engine compatibility are out of scope.
