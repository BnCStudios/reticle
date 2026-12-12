# Safe-integer positions on generic Array-like values

Generic Array-like methods make one observable length read, preserve
ToLength's exact integer range through 2^53−1, and convert each visited
position to its canonical property key. The same ordinary descriptor
transport is used for objects and admitted callable receivers, including
accessors with the original receiver, inherited values, and sparse holes.

Real Arrays still have a 32-bit exotic length. In particular, pushing onto
a true maximum-length Array can write the ordinary named property
"4294967295" before the later ArraySetLength RangeError. Ordinary array-like
overflow instead raises TypeError before indexed writes. Copying methods
validate the real Array result length at allocation, after any earlier
observable coercions. Finite windows near the integer limit run only their
actual positions, and long searches/traversals pay the existing work budget.
Proxy semantics, callables without owned descriptors, async operations,
and wide sort/species continuation are outside this step's verified scope.

Reference: unchanged originals at the pinned Test262 commit, run in every
required mode in the native VM and actual offline Chromium 158.0.8127.107.
52 originals (104 modes) pass because of the implementation; 53 originals
(106 modes) already passed and gained independent verification only.
12 authored cases, 83 matching assertions, and three explicit existing
WorkLimit refusals are not Test262 credit. Full prior coverage is retained
only after all 11,533 previous originals reproduce their native mode output.
The pinned denominator remains 53,832, not this 262-file verification sample.
