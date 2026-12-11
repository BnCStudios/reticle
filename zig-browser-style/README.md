# Bounded style kernel

Pure Zig author-style cascade. No allocator, I/O, libc, or third-party dependency. The CSS input remains borrowed by the parsed program and must stay alive and immutable. An invalid replacement leaves the old program intact.

## Selector and cascade subset

- Optional type or universal selector, one ID, up to four classes per compound, selector lists, child (`>`) and descendant (whitespace) combinators. Specificity uses the most specific **matching** list branch and cascades per property. Equal precedence uses the last declaration.
- Attribute presence, equality, token (`~=`), language-prefix (`|=`), prefix (`^=`), suffix (`$=`), substring (`*=`), and optional comparison flag `i` or `s`. Attribute and tag names compare ASCII-insensitively; ID, classes and attribute values normally compare exactly. Quoted attribute selectors do not support escapes.
- `:root`, `:enabled`, `:disabled`, `:checked`, `:first-child` and `:last-child` use explicit caller-supplied facts. Element relationships, attributes and checked/disabled semantics must be derived by the HTML caller. The ancestors slice contains real elements, **nearest parent first**, and excludes the target.
- Author `!important` outranks normal inline style. Important inline declarations outrank important stylesheet declarations. Normal inline declarations outrank normal stylesheet declarations. Sibling combinators, functional and dynamic pseudos, pseudo-elements, escaped names, namespaces, stylesheet layers, user and UA origins, and at-rules are not implemented. Comments are accepted between rules, not embedded in declarations or selectors.

## Properties

- `display`: `block`, `inline`, `inline-block`, `none`. `white-space`: `normal`, `nowrap`, `pre`, `pre-wrap`. These are cascade results; downstream layout can support a smaller subset.
- `color`, `background-color`, `border-color`: opaque `#RGB`, `#RRGGBB` and the 16 basic CSS named colors. Alpha, functions and theme/system colors are unsupported.
- `width`, `height`: positive integer pixels. `border-width`, per-side `margin-*` and `padding-*`, and one-to-four-value shorthand `margin` and `padding`: nonnegative integer pixels, or unitless zero. This is a strict subset: percentages, auto, negative margins, floats, or fractional pixels are not accepted.
- `box-sizing`: `content-box` or `border-box`. Values not assigned by matching rules are null. The engine consuming this API owns inheritance, initial values, layout, and painting.

`Program.compute(element)` is the original context-free API. `Program.computeWithContext(element, ancestors, inline_style)` performs the same cascade with optional inline declarations and full ancestor matching. For an HTML `[class]` selector pass the raw `class` attribute as well as its tokenized class list.

Limits: 16 KiB source, 32 rules, eight declarations per rule, 256 bytes per selector (64 bytes per identifier), at most eight list arms and eight compounds per selector, at most 64 selectors and 128 compounds across the sheet. Match inputs are bounded to 64 ancestors, 16 classes and 24 attributes per element, and 256 bytes per attribute value. Unsupported selector/property/syntax rejects the entire sheet; there is no forgiving web CSS parser here. Descendant matching uses dynamic state bounded by selector length and ancestor depth, not a recursively branching matcher.

With Zig 0.17.1:

```sh
zig build audit -j2 --summary all
zig build audit -Doptimize=ReleaseSafe -j2 --summary all
```

Both modes verify the native cascade API plus formatting and an actual x86_64 freestanding compile.

### Pinned stock-font advance checks

`zig build test-ascii-advances` checks the pure Zig advance and refusal
arithmetic, including distinct drawing pens and layout carets. The optional
`tools/stock_tracking_regression.py` compares native stock shaping with
Chromium Range widths. Pass the pinned Chrome headless shell, Zig executable,
and the four production-pinned SFNTs in Inter Regular, Inter Bold, DejaVu
Sans Mono, DejaVu Sans Mono Bold order; see `--help`. The Linux reference
uses the same files through fontconfig and refuses mismatched stock faces.

The positive comparison covers 544 admitted authored runs. The new path
accepts bounded single-word ASCII tracking in the pinned Tailwind profile,
not tracked multiword runs, combining clusters, arbitrary faces or complete
text raster parity. The reference harness is test-only; it produces no
native page frame or standards-corpus credit.
