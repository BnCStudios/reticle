# CSS scalar division and the unchanged Tailwind code pane

Dividing two CSS scalar numbers directly avoids rounding a reciprocal before multiplying it. Unitless line height stays inheritable, and it picks up each node's own font size. The correction routes through ordinary CSS calc, rather than rounding the capture-specific 1/64px validator. Focused Zig font and line-height tests pass.

On the unchanged frozen Tailwind Vite page, native measures 20px leading on all six live nodes in the first code pane, accounts for both real rows and all six text tokens, and reaches the same 116px shell height and 469.59375px PRE inline extent seen in independent pinned Chromium. Copy bounds and header remain exact. No paint bytes, new frame, or full suite credit.

To reproduce, prepare the v250 title lab, then apply the verified v252 Tailwind overlay. Verify this checkpoint's overlay source hashes, apply its unified_diff on that disposable checkout, and verify the output hashes. Run the provided harness with the captured page, two exact sheets and four fonts. See chromium-geometry.py for the separate pinned reference. Do not apply the tracing overlay to the normal renderer.
