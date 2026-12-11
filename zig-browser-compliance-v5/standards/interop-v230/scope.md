# v230: native Iterator.zipKeyed and computed shadow lists

Iterator.zipKeyed shares the real Zip iterator state machine, with ordered
own-key capture, live own-descriptor and Get order, keyed padding, and fresh
null-prototype result objects. The bounded private key vector leaves visible
result object identity and existing object limits unchanged. Twenty-three
untouched Test262 files pass both modes on pinned Chromium and native.
Two apparent baseline passes and independent Proxy, class, fixture, object
capacity and function-identity cases were not credited. All 18,801 prior
native raw diagnostics remained unchanged. CLI 16/16, diagnostic VM 226/226.

Native CSSOM computes actual box/text shadow lists from the same validated
syntax, resolving lengths at the declaration, retaining currentcolor through
inheritance, and resolving it at the queried element. It serializes optional
blur/spread defaults, signed offsets, inset order, lists, and computed color;
computed CSSOM support is not shadow paint support. Both whole unchanged
WPT files pass all 11 assertions and round-trips. Twenty-three additional
authored cases match pinned Chromium, including inheritance, list order,
computed-negative blur clamping, scheme color and invalid inputs. CSSOM
computed units 102/102.

Pinned CSS 2,976/40,514 (7.35%), JavaScript 9,503/53,832 (17.65%),
HTML tree 1,956/1,973 (99.14%). One of ten exact original scripts-off first
frames and all 2,067 retained renderer replays unchanged.
