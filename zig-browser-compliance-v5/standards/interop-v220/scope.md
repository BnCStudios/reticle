# v220: native lazy Iterator.prototype.flatMap

The pure Zig VM now maps lazily into independent inner iterators and closes
them in the order specified for iterator helpers. The change preserves
original abrupt completions, bounds native dispatch depth and does not
change product or test defaults. ECMAScript 2026 §27.1.3.3.6:
https://tc39.es/ecma262/2026/multipage/control-abstraction-objects.html#sec-iterator.prototype.flatmap

Pinned Test262: all 47 exact original files passed both modes in Chromium
Headless Shell 158.0.8127.107. Native Zig passed 34 modes with real
assertions, corresponding to 17 complete and newly credited files. The
other 30 files remain held: 26 syntax, 2 runtime support, 1 object limit,
and 1 zero-assertion. The closed ledger retains all 18,445 previously
credited native raw-mode results unchanged. Authored: 26/26, normal CLI:
16/16, VM diagnostic: 207/207 at the existing 64 MiB soft stack.

Combined renderer: 347 cascade, 379 intake, 127 layout tests passed;
2,067 retained inputs unchanged. Same Bootstrap Dashboard is the only
nonblank first frame of ten frozen original pages, scripts off.
Pinned totals: CSS 2,957/40,514 (7.30%), JavaScript 9,319/53,832
(17.31%), HTML tree 1,956/1,973 (99.14%).
