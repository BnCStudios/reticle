# v92 absolutely positioned preferred-aspect-ratio sizing

This independent second wave builds on ordinary-ratio v92. It implements
one definite determining axis for text-free absolutely positioned boxes:
an authored size, including a resolved percentage, or an inset-definite
axis when both preferred dimensions are auto. The ratio-dependent axis uses
native aspect-ratio transfer. Percentage dimensions use the actual containing
padding box, not inset-modified free space. Independent authored bounds,
box-sizing, and existing inset-origin and auto-margin placement still apply.

For flat horizontal direct-body static placement with a definite authored
dimension and a certified prefix, the existing normal-flow probe measures
only the hypothetical origin. Its synthetic nonempty vertical cursor
avoids collapse-through and cannot enter the render tree or affect actual
following boxes. Existing nested containing blocks take their measured
normal-flow geometry. Doubly unconstrained sizes, unproved clipping, fixed
position, children with intrinsic contributions, fractional results and
orthogonal writing modes are not newly certified.

* 20 closed abspos stock original reftests; 9 new exact pass relationships
  independently measured in Zig and pinned Chromium. All nine previously
  refused. Inputs and references are verified against pinned WPT Git blobs.
* 9 authored visible full-raster native/Chromium matches and exact pinned
  Chromium rectangles; 4 atomic negative controls.
* 219 intake ReleaseSafe tests, including two new native ratio unit tests.
* All 13 first-wave original positives (26 test/reference endpoints) are
  byte-identical on this final binary. Old default opt-out retention:
  2,067/2,067 byte-identical (1,852 native frames, 215 refusals).
* Final isolated native binary checksum:
  898f4a46cc1245ddd957eec60530261b82b4132aff3654c1cc1cf0657ce6cb01
* WPT revision 87fa1c988337be8a0629c8f78d7a89c8d29d8c32. Chromium headless
  158.0.8127.107 SHA b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614.
