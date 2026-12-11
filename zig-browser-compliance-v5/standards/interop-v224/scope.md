# v224: computed object methods and place alignment declarations

Ordinary JavaScript computed object methods evaluate their key once, share
the existing receiver and non-constructor closure semantics, and retain
a stable canonical name when inspected. Symbol methods reflect the symbol
description. HomeObject/super, generators, and async methods are not
added by this slice.

58 whole Test262 originals, 110 applicable modes, were audited against
the pinned Chromium executable. 23 newly verified originals pass in
both modes: five object method cases, 17 Iterator.concat cases, and one
Iterator.prototype.flatMap case. There is no Zip credit. All 18,581
previously derived raw mode diagnostics stayed unchanged. The CLI passed
16/16 and the diagnostic VM suite 213/213.

CSS declaration transactions now share one grammar for place-content,
place-items, and place-self, including the omitted baseline counterpart
for place-content. Setting, reading, serializing, and removing these
shorthands operate on their actual longhand pair with CSS priority.
This is declaration state, not new layout support. The declaration
suite passed 359/359; all ten authored state controls matched pinned
Chromium, as did twelve complete assertion groups in the three exact
official fixtures. Five official assertion groups disagree with the
pinned Chromium, so none of those three whole files is counted.
See https://drafts.csswg.org/css-align-3/#propdef-place-content.

Pinned suite totals: CSS 2,960/40,514 (7.31%), JavaScript 9,393/53,832
(17.45%), HTML tree 1,956/1,973 (99.14%). All 2,067 retained render results
stayed unchanged. Cascade 348, intake 379, layout 127. One of ten
unchanged frozen pages rendered a meaningful native first frame with
scripts off. Both Bootstrap renders were unchanged.
