# reticle-css

Standalone, bounded, pure-Zig 0.17.1 CSS engine covering the core features modern web pages rely on.

## Modules
- `src/tokenizer.zig`, `parser.zig`, `declarations.zig`, `supports.zig`, `media_query.zig`: Bounded CSS tokenizer, stylesheet parser, error recovery, inline declaration parser, `@supports`, and Media Queries Level 4 evaluation (`min-width`, `max-width`, `min-height`, `max-height`, single and double range syntax `<`/`<=`/`=`/`>=`/`>`, `prefers-color-scheme: dark|light`, `prefers-reduced-motion: reduce|no-preference`, `orientation: portrait|landscape`, `resolution` and `-webkit-device-pixel-ratio`, `calc()` in lengths, fixed answers for `hover`, `pointer`, `prefers-contrast`, `forced-colors` and similar features, `and`/`not`/`or`, parenthesized conditions, and comma-separated media query lists).
- `src/selector.zig`, `selector_parser.zig`, `selector_match.zig`: Tag, `#id`, `.class`, `*`, all 7 attribute operators (`[attr]`, `=`, `~=`, `|=`, `^=`, `$=`, `*=`), combinators (` `, `>`, `+`, `~`), escapes in names (`.md\:flex`), Selectors Level 4 pseudo-classes (`:first-child`, `:last-child`, `:only-child`, `:nth-child(An+B [of S])`, `:nth-last-child(An+B [of S])`, `:first-of-type`, `:last-of-type`, `:only-of-type`, `:nth-of-type(An+B)`, `:nth-last-of-type(An+B)`, complex `:not(...)`, forgiving `:is(...)`, zero-specificity `:where(...)`, `:hover`, `:focus`, `:disabled`, `:checked`; in style sheets also `:focus-visible`, `:link`, `:required`, `:read-only`, `:placeholder-shown`, `:lang()`, `:open` and more), exact `(a, b, c)` specificity, and bounded recursion depth.
- `src/color.zig`, `length_value.zig`, `math.zig`, `variables.zig`, `custom_properties.zig`, `properties/`: Colors (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`, `rgba()`, `hsl()`, `hsla()`, `transparent`, `currentColor`, CSS named and system colors, `oklch()` and the other CSS Color 4 functions, all `color()` spaces, `color-mix()`, `light-dark()`, relative colors), lengths (`px`, `em`, `rem`, `%`, `vh`, `vw`, `pt`, `pc`, `in`, `cm`, `mm`, `0`), unit-safe `calc()`, cycle-safe bounded `var(--name, fallback)` resolution, registered `@property` values in dependency order, and shorthand expansion (`margin`, `padding`, `inset`, `border`, `border-radius` including elliptical `/` syntax, `background`, `flex` including `initial`, `gap`, `font`).
- `src/cascade.zig`, `property_table.zig`: Origin (`UA < author`), `!important`, inline style, specificity `(a, b, c)`, source order, inheritance (`color`, `font-size`, `line-height`, `text-align`, `visibility`, `--*`), CSS-wide keywords (`inherit`, `initial`, `unset`, `revert`, `revert-layer`), and `all`.
- `src/registered_property.zig`: `@property` with its syntax, inheritance and initial value.
- `src/tests.zig`: Comprehensive unit test suite covering Selectors Level 4, specificity, Media Queries Level 4, values, `calc()`, `var()` cycles/fallbacks, shorthands, cascade ordering, malformed/oversized input bounds, and a `FailingAllocator` OOM sweep.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build freestanding --summary all
zig build fmt-check --summary all
```
