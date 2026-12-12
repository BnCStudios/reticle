# Number and Boolean wrapper intrinsics

Number and Boolean now resolve to stable native callables. Their prototype
objects carry the spec's own +0 and false slots, while boxed instances keep
their slots independently from later prototype changes. Direct reads and
assignments, ordinary closure/bound interop, reflection, and getter calls
use the same backing owners and actual receivers. The Number statics retain
their alias identity with the global parse functions and Chromium's own-key
insertion order. Same-realm wrapper construction respects signed zero,
conversion errors, bound constructors and the observable order of argument
reads, conversion and newTarget prototype lookup.

The pinned comparison evaluates unchanged Test262 files and all required
strict/sloppy modes, using actual offline Chromium Headless Shell as the
reference. 128 originals (255 modes) require this implementation; 10 more
(20 modes) independently passed before it and were not previously verified.
No other credit is inferred, and the 12 authored cases are not counted.
Previous credit is carried only after exact retention of all 11,395 prior
originals. The pinned denominator is 53,832, not the scoped 190-file sample.

Numeric Intl formatting, other realms, callable prototype-edge mutation,
arbitrary globals, and general class heritage are not added here.
Number.prototype.toLocaleString has distinct own metadata and a real
Number brand check; invocation on a valid Number explicitly refuses
because it has no native locale formatter. Its two reflection originals
do not verify formatting.
