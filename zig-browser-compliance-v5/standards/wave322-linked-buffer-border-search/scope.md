# Fixed linked styles, buffer slicing, and targeted parity
The original ten frozen script-disabled archive profiles retain one
nonblank native frame (Bootstrap Dashboard). With its exact archived CSS
and eight font faces, https://www.mozilla.org/en-US/ now compiles all 414
admitted rules rather than stopping at its 256-rule storage allocation.
It still emits zero bytes at UnprovedBackgroundImageRoute. No archive
CSS or HTML change. No feature, pseudo, image availability, selector,
compound, or source byte cap changed. Ordinary managed initial linked
sheets use measured rule storage with the existing independent 512 rule
ceiling. Controls at 256, 257 and 512 match whole Chromium frames; the
513th rule and still-unproved transition semantics emit no frame.
All 2,067 prior renderer outputs remain identical.

ArrayBuffer.prototype.slice copies real fixed bytes into its validated
species result within transaction ownership; Math.f16round shares the
existing exact half-float machinery. 28 genuine new Test262 files and
20,385 old modes retained; no additional count from Math metadata.
Updated JavaScript: 10,333/53,832. Two original CSSOM logical border
width files pass all 22 assertions; this measures computed declarations,
not layout/paint. CSS: 3,015/40,514. The HTML tree resolves three SEARCH
adoption and generic closing differences toward pinned Chromium, and
the other 1,970 outputs remain byte-identical. Those three disagree with
upstream WPT, so shared tree coverage stays 1,956/1,973.
