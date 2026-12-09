# Checkpoint 60: exact CSS block sizing, float clearance and filter CSSOM

**2,282 / 40,514 original pinned CSS WPT variants (5.63%)**,
up **92** since checkpoint 59, with all **2,190** retained.

- A final ordinary text block can paint overflow without changing its used box
  height or growing the old action hit area. Effective positive max-height caps
  separate a trailing child strut only when the cap actually binds.
- Physical fractional preferred heights are retained exactly until an integral
  min/max determines the used height. No generally rounded fractional boxes.
- A narrowly bounded same-formatting-context empty clearance chain defers the
  placement of its inner float until the outer clearance is known.
- Optional pinned local Noto Sans Symbols 2 resolves checked punctuation bytes
  using the actual fallback glyphs. No downloads or bundled fonts.
- Typed filter and backdrop-filter specified and computed values match six full
  original CSSOM harnesses (622 subtests). This does not implement filter paint.

The 75 targeted originals were compared against pinned Chromium, with the
unchanged inputs and reference relationships. Additional matches, historical
replay, and attribution are in the
[sealed ledger](../zig-browser-compliance-v5/standards/goal-css60/release-css-progress.json)
and [coverage breakdown](../zig-browser-compliance-v5/standards/goal-css60/coverage-summary.json).
New measured coverage is not all newly implemented behavior. Test provenance,
unsupported cases and Chromium reference failures never count as passes.

ReleaseSafe: **152 cascade, 133 intake, 56 layout**. AArch64 freestanding
intake also compiled. WPT pin: `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
Reference: Chromium Headless Shell `158.0.8127.107`.
Native evidence renderer SHA-256: `b7e7bae26408b7dcd36f8267b4d11933ca682f5d2675219944fde61f9f28dd62`.
No new runtime library dependencies.

Separate and unchanged: **1,326 / 1,973 (67.21%)** on the pinned HTML tree
records, **5,384 / 53,832 (10.00%)** on the pinned Test262 language set.
No general webpage rendering or Web API parity claim.
