# Bounded document layout prototype

`zig build audit -j2 --summary all` on Zig 0.17.1.
`zig build test-layout` runs the kernel tests, and `zig build audit-map` lists
live source line counts.

Use `measure(blocks, options)` for output capacities, then `layout` into
caller-provided box and line arrays. Each line references byte offsets into
its own block input. Boxes, line rectangles, and document height are in
document coordinates; `Box.visible` and `hitAction` use viewport coordinates.
Pass only `boxes[0..result.boxes_written]` to `hitAction`. IDs must be nonzero
and unique per document. A rejected layout leaves both output arrays untouched.

This kernel implements vertical flow, fixed cell metrics, column wrapping, and
explicit newlines for printable ASCII. It does not implement CSS, font shaping,
Unicode, browser event dispatch, or generation/invalidation. A disabled or
fully clipped control retains layout geometry but is not actionable. Real
browser integration and Chromium comparison are not part of this test.

## Authored box metrics

An omitted `Block.padding` preserves the uniform `Options.padding`. With an
explicit `Insets` value, each included side is independent and unspecified
sides are zero. The intake layer can resolve fallback per side before passing
an explicit value. A uniform `border_width` sits outside padding and counts
as part of the painted and actionable border rectangle. Four optional
nonnegative margins sit outside the box and never hit-test. Horizontal margins
reduce available width; vertical margins add to the prototype's existing flow
gap instead of collapsing.

`content_width` and `content_height` are authored dimensions: in
`.content_box` (default) they define inner text space; in `.border_box` they
include padding and border, never margin. Missing width consumes the remaining
viewport width; missing height follows line content. Widths must fit at least
one glyph and remain inside the viewport with horizontal margins. A fixed
height must hold all lines. Impossible metrics fail without an output change.

`white_space` defaults to the former fixed-column/newline behavior. HTML
normalization is the caller's job: this API never rewrites source bytes.
`.pre_wrap` keeps source spaces/newlines and prefers fitting space boundaries
while still hard-wrapping unbroken runs. `.pre` and `.nowrap` do not
automatically wrap; too-wide lines fail explicitly rather than creating
overflow geometry. A caller passing `.nowrap` should normalize source
whitespace before layout. This remains an ASCII fixed-cell layout, not the
complete CSS inline formatting or line-breaking algorithm.
