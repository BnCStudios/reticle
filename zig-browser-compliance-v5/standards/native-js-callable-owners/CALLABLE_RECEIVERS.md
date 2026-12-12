# Ordinary callable objects as real JavaScript receivers

The VM preserves callable identity when an array method reads function
properties or calls its callback. It looks up each indexed property only
once, keeps missing slots distinct from getters returning undefined, reads
length before validating the callback, and produces ordinary arrays for
non-array receivers. Array.from follows admitted iterator hooks or ordinary
array-like reads on the same function receiver.

Object descriptor conversion and bulk descriptor collection now invoke
getters with the original callable, not its internal heap representation.
Object integrity and Reflect use that backing store for fully modeled
ordinary functions or bound functions. Getters/setters receive the actual
receiver, including explicitly passed primitives. Unsupported class
mutation, exotic/native callable integrity, callable prototype reassignment,
and callable array mutators are not included.

The installed native fixture validates unchanged Test262 originals and the
existing hosted assertion path. No Test262 helper was changed. The published
gains require all paths' required modes in both native and pinned Chromium.
The two addition lists deliberately separate engine fixes from tests already
passing but not previously credited. This is implementation coverage, not
complete ECMAScript conformance, author test-count inflation, or site credit.
