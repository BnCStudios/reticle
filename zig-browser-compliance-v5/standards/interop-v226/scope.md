# v226: native Error identity, empty CSS tables, and the React hero frontier

## JavaScript
Ordinary Error constructors and their prototypes have real stable native identities.
Instance lookup uses the real prototype, with live ordinary property descriptors,
and distinguishes the error brand from the shared ordinary prototype. This does
not implement general callable prototype ancestry, Error instance prototype
mutation, aliased construction, or the rest of the Error constructor family.

Fifty previously failing whole Test262 originals passed both normal modes in
the native harness and pinned Chromium, including two cases held at constructor
identity in v225. Nine other originals remain held. The authored set covers
actual native identity, descriptors and receiver safety; eight cases explicitly
remain unimplemented. The 18,649 older raw mode diagnostics are independently
replayed against the immediately preceding native executable. VM 218/218; CLI 16/16.

## CSS
Childless, separately bordered CSS tables with proved definite content-box
dimensions lower to the normal outer box painter while keeping the original
computed table role. No row or track is invented, and collapse, undeclared size,
rounded corners, and fractional/uncertain effects stay behind their guards.
All six original CSS2 reftests paired exactly with their unmodified reference
within each engine at both 800×600 and 641×417: 12 full comparisons. That does
not imply cross-engine pixel identity. Five negative controls refused with no output.

## Original pages
The exact React desktop header and its one-child flex hero title can be admitted
with original DOM ownership and stock font metrics. Measured placement keeps
fractional geometry; the exact trace on the frozen original reaches the next
CTA wrapper (DOM197) after accepting the hero title (DOM193). The trace adds
only observation; the release executable has no debug instrumentation. The
CTA is still held and no native React frame or interaction is claimed.

One of ten originals rendered a nonblank native first frame, scripts off.
The Bootstrap frame pair is unchanged and all 2,067 retained outputs replayed
without change. Cascade 349, intake 381, layout 128. Pinned suites: CSS
2,968/40,514 (7.33%), JS 9,454/53,832 (17.56%), HTML tree 1,956/1,973 (99.14%).
