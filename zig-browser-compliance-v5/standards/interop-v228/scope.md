# v228: empty inline table line boxes and native Error branding
The CSS lane preserves authored inline-table display. A source-owned, childless
separated-border table with definite content size is independently sized and
painted, then aligned as its sole line atom with a synthesized bottom-edge
baseline. The normal anonymous line's descender remains in flow, without
inflating the paint box. All six unchanged CSS2 originals match their complete
unmodified references in both engines separately at 800×600 and 641×417.
Native and Chromium geometry agree for attached following blocks and a short
atom. Other inline participants, nonempty tables, collapsed borders, explicit
margin, and unproved center alignment are refused without output.

JavaScript Error.isError checks the actual internal native error brand rather
than public fields, prototypes, or user callbacks. Five exact Test262 originals
pass both modes. Apparent passes requiring missing SuppressedError or Error.stack
behavior were withheld, as were separate class, RegExp, and cross-realm cases.
All 18,781 prior raw mode results matched. CLI 16/16, diagnostic VM 222/222.

Pinned CSS 2,974/40,514 (7.34%), JS 9,475/53,832 (17.60%), HTML tree
1,956/1,973 (99.14%). One of ten original native first frames, scripts off;
Bootstrap pair unchanged. All 2,067 retained replays unchanged.
