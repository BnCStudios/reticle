# Logical CSSOM axis readback

The newly admitted source-backed lane is a plain same-writing-mode block
flow, either empty or with one empty, unframed direct child. A valid
physical author dimension is required before percentages can use it.
Inline auto uses the matching definite containing axis; block auto and
the admitted min/max-content cases use the actual direct child's
authored dimension. No clientWidth, browser measured intrinsic input,
synthetic child or approximate font metric enters the native calculation.
The existing length kernel handles local font units and nonnegative math.

Minimum auto is resolved according to block vs flex/grid parent display:
a plain block minimum becomes 0px and a flex/grid item retains auto.
Symbolic percentage physical basis for min properties remains unresolved.
Positioned/framed flows, orthogonal writing modes, missing percentage
bases and unproven intrinsic input are held. This is a bounded CSSOM
getter, not new live DOM integration or renderer support.

Pinned used sizes enter as CSS float precision and are truncated to the
nonnegative 1/64 CSS-pixel layout lattice, then emitted with the pinned
bounded six-significant-digit/ties-even style. This exposed a real gap:
40% of 96px resolves to 38.3906px and resubmitting that serialized width
resolves to 38.375px, rather than pretending the round trip is invariant.
The serializer admits fixed-format magnitudes only.

Four unchanged originals match all 32 assertions (7/7 each used axis,
9/9 each minimum). Fourteen independent Chromium layout/readback controls
match both assignment steps, six explicit invalid or unsupported guards
behave as intended, 317 older CSSOM results are exact, and 115 Zig units
pass. Two further border-width originals were only surveyed, not counted.
