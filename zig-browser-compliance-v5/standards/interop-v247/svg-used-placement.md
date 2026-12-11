# Native positioned SVG geometry

The ordinary absolute inline SVG path records the actual identified
relative owner, containing padding origin, resolved local axes and
detached geometry before layout shifts the child into global coordinates.
The reader cross-checks both IDs and independently preserved layout
rectangles in the final frame. The observer has no role in paint admission.

Two real intake tests verify the ordinary 5×5 SVG at (47,33) and the
bordered-parent control at (55,41). The latter specifically proves the
padding origin (12,14) is not the outer box origin. Corrupting the child
rect causes a refusal. A standalone bounded store test also passed.

Fractional, fixed, or ambiguous owners remain outside this path.
No new clipping, filter, SVG mask or linked site admission is inferred.
