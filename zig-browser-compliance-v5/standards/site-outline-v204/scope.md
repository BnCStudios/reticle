# Bounded outline shorthand math after the v203/v204 longhand repair

The physical v203 copy first takes the sealed outline-longhand prerequisite
(its resulting cascade is byte-identical to v204); the separate shorthand
patch applies directly to that v204 source. It reuses the same author-token
lifetime, typed signed math parser, width clamp, real element/root font
basis, and deferred cascade priority. No extra public storage, no added
ink path. The shorthand validates every token before publishing any
longhands. Missing color resets to currentColor; missing width resets to
medium, missing style resets to none. The independent signed offset is
never reset. Duplicated length or percentages cannot partly win.

Ten authored static comparisons through actual v203 native intake/layout
and pinned Chromium prove equivalence with canonical declarations, with
geometry plus complete outline paint records on native and computed
width/style/color/offset on Chromium. These cover token order, negative
width clamping, offset unchanged at -2px, shorthand defaults, cascade
priority, and rejection preserving a prior winner.

Unchanged pinned WPT originals (87fa1c988337be8a0629c8f78d7a89c8d29d8c32)
are carried as reference. The single exact shorthand calc uses
`calc(2em + 3ex)`; Chromium accepts it but native must hold it because
there is no available verified x-height basis in this outline cascade
path. Viewport-dependent calc is held too. Six exact dotted permutations
retain one typed width/style value natively. Pinned Chromium computes the
same shorthand for all six, but orders it color/style/width, unlike the
unchanged WPT's expected width/style/color. This is a serialization split,
not an enrollment. Chromium refused all four exact invalid shorthand
operations. No full test-file or CSS score claim, pixel equivalence,
renderer CLI rebuild, shared edits, or push.
