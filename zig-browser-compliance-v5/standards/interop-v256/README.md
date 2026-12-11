# v256: fixed JS byte storage, overflow CSSOM and SVG source ownership

The native VM now implements fixed transaction-owned ArrayBuffer storage and bounded numeric DataView reads. Real buffer/view identity, bounds, endianness, extraction and checked construction use shared engine state instead of array substitutes. The pinned branch gains 160 original Test262 files (320 modes), with all 19,639 prior raw results retained. Numeric writes, resizing, detach, transfer, BigInt64, Float16, SharedArrayBuffer and TypedArray remain outside this increment.

Native CSSOM passes 47 assertions in five untouched original files covering scroll controls, legacy WebKit display and resize. Previously proved traces remain unchanged; no layout or paint credit is inferred. Ordinary SVG clipping now revalidates actual source ownership and resolved ink at draw time. The two unchanged authored supplemental crops match all 364 pinned Chromium pixels, and the normal staged CLI keeps their previous output.

Frozen scores: CSS 3,009/40,514 (7.43%), JS 10,092/53,832 (18.75%), HTML tree 1,956/1,973 (99.14%). The integrated ordinary renderer still has 1/10 original scripts-off frames, Bootstrap, unchanged with all 2,067 prior result records. It also passes the earlier eight intrinsic RGB8 image frames and four GBK/GB18030 real HTTP controls.
