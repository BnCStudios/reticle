# v225: literal super reads, computed outline lengths, and an original CSS table reftest

Ordinary object-literal methods retain their actual creation home object.
A bounded super member read walks its current native prototype and
supplies the original receiver for inherited getters and method calls.
The member does not grant a write, constructor, class, generator,
dynamic evaluation, or host capability. Eleven whole Test262 originals
passed in both strict and sloppy modes compared with pinned Chromium;
two other originals remain held at Error constructor identity. All
18,627 prior raw-mode diagnostics were unchanged. CLI 16/16 and VM
diagnostic 216/216. The authored null-base/key-coercion difference is
recorded without credit.

Computed outline width and offset reuse native contextual length math.
The stock profile snaps small nonzero magnitudes to at least one pixel
and larger magnitudes toward zero; computed values are independent of
the stroke style. The exact original width file passed all nine
assertions, and all 111 authored controls matched pinned Chromium.
The original offset file is not credited: pinned Chromium refuses its
inset keyword.

A narrow direct-body CSS table profile keeps original DIV source
identity and table roles, solves existing automatic tracks, and paints
the real row boundary under its original owner. Its table starts after
the actual measured paragraph, not a hardcoded viewport position. The
complete untouched vertical-align-121 XHTML test and its untouched
reference match pixel-for-pixel with each other in both engines at
800×600 and 641×417. This is a reftest pass in each engine, not pixel
identity across engines.

Pinned suite totals: CSS 2,962/40,514 (7.31%), JavaScript 9,404/53,832
(17.47%), HTML tree 1,956/1,973 (99.14%). All 2,067 prior retained
outputs were unchanged. Cascade 348, intake 380, layout 127.
One of ten original scripts-off first frames rendered; the Bootstrap
frame pair is unchanged. Neither the Tailwind nor React full page
is claimed here.
