# v258: numeric byte writes, logical sizes and ordinary HTML/source-order fixes

Fixed numeric DataView setters now write the same transaction-owned bytes observed by aliasing views. Bounds and conversion ordering, floating point, byte order and rollback are exercised directly. 147 exact new Test262 originals pass through the native VM, including 36 getter cases newly enabled by genuine nonzero writes. All 19,959 earlier raw modes are unchanged.

Four pinned logical-size CSSOM originals newly pass through source-backed readback; 32 new original assertions and prior controls are measured, not a layout/paint score. Synthetic table fragment root ownership corrects four authored cases with pinned originals retained. Bounded XML-shaped text/html byte detection and optional inert declaration prefix match six true HTTP/render controls. Actual ordinary clipped SVG native source paint ordering is now recorded and validated; four pinned authored references match 728 pixels of native output, with the earlier effect holds preserved.

Pinned scores: CSS 3,013/40,514 (7.44%), JS 10,239/53,832 (19.02%), HTML tree 1,956/1,973 (99.14%). The full frozen scripts-off original suite still has a single native page, Bootstrap, with identical pixels and all 2,067 previous renderer records unchanged. Same-input positioned RGB8 authored output is retained.
