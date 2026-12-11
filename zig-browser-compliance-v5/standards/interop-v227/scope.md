# v227: native AggregateError
AggregateError creates a native error with its own typed ordinary realm
prototype and a fresh non-enumerable errors array. Construction orders message
coercion, cause lookup, and consumption of the actual iterator. It preserves
the observed abrupt completion and the distinction between list identity and
contained object identity. Callable options, non-string primitive iterator
prototype paths, and nondefault constructor ancestry remain outside scope.

Sixteen formerly failing original Test262 files pass in both required modes
against pinned Chromium, 32 modes total. No harness fixture was changed to
earn credit. The remaining candidates are not included: two bounded-object
cases, one unsupported harness callback/sequence route, and cases depending
on separate constructor/global/Proxy behavior. The prior 18,749 raw modes
all reproduced unchanged. Native VM 220/220, CLI 16/16, plus 28 matching
authored controls and four intentional refusals.

CSS 2,968/40,514 (7.33%); JavaScript 9,470/53,832 (17.59%); HTML tree
1,956/1,973 (99.14%). All 2,067 prior renderer outputs were unchanged.
One of ten originals still produces a native nonblank scripts-off first frame.
The exact Bootstrap Chromium and Zig frames remain unchanged.
