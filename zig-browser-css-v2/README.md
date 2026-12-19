# zig-browser-css-v2

Standalone, bounded, pure-Zig 0.17.1 CSS engine covering the core features modern web pages rely on.

## Modules
- `src/parser.zig`: Bounded CSS tokenizer, stylesheet parser, error recovery, inline declaration parser, and `@media` evaluation (`min-width`, `max-width`, `prefers-color-scheme: dark|light`).
- `src/selector.zig`: Tag, `#id`, `.class`, `*`, all 7 attribute operators (`[attr]`, `=`, `~=`, `|=`, `^=`, `$=`, `*=`), combinators (` `, `>`, `+`, `~`), pseudo-classes (`:first-child`, `:last-child`, `:nth-child(an+b)`, `:not(...)`, `:hover`, `:focus`, `:disabled`, `:checked`), and exact `(a, b, c)` specificity.
- `src/values.zig`: Colors (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, `rgb()`, `rgba()`, `hsl()`, `hsla()`, `transparent`, `currentColor`, CSS named colors), lengths (`px`, `em`, `rem`, `%`, `vh`, `vw`, `pt`, `0`), cycle-safe bounded `var(--name, fallback)` resolution, and shorthand expansion (`margin`, `padding`, `border`, `border-radius`, `background`, `flex`, `gap`, `font`).
- `src/cascade.zig`: Origin (`UA < author`), `!important`, inline style, specificity `(a, b, c)`, source order, inheritance (`color`, `font-size`, `line-height`, `text-align`, `visibility`, `--*`), and CSS-wide keywords (`inherit`, `initial`, `unset`).
- `src/tests.zig`: Comprehensive unit test suite covering selectors, specificity, `@media`, values, `var()` cycles/fallbacks, shorthands, cascade ordering, and malformed/oversized input bounds.

## Verification
```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build fmt-check
```
