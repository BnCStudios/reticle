# v219: synchronous iterator disposal

This native VM implements Iterator.prototype[Symbol.dispose]. It performs a
live GetMethod for return, calls it with the receiver and no arguments if
present, and ignores the result. It does not read next. Getter or call
failures propagate. This does not implement using declarations, async
disposal, or alternate realms. It changes no product or test defaults.

The six new, exact original Test262 files are disjoint from v218. All
12 applicable modes passed against both native Zig and pinned Chromium.
All 18,433 previously credited raw mode diagnostics and exit results
were unchanged, and all 28 authored cases passed. CLI: 16/16 with
normal defaults. VM diagnostic gate: 205/205 with its existing 64 MiB
soft stack profile. CSS remains 2,957/40,514 (7.30%); JavaScript rises to
9,302/53,832 (17.28%); HTML tree remains 1,956/1,973 (99.14%).
These are pinned inventories, not an overall compliance measurement.

The separate parser-boundary receipt records an unsupported direct
assignment path without counting it as a pass. Neither the original
test inputs nor the retained raw baseline were rewritten.

Combined renderer: 347 cascade, 379 intake and 127 layout tests;
2,067 retained outputs unchanged. The same Bootstrap Dashboard was
the only nonblank original first frame of ten, with scripts off.
