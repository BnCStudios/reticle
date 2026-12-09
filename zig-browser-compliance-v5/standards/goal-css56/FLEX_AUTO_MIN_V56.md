# Flex inline sizing and automatic minimum

This is a bounded non-replaced horizontal Flexbox change. The existing glyph
measurement supplies the true max-content flex basis (when needed) and the
min-content contribution. The automatic minimum is constrained by a definite
preferred width and max-width; a definite authored min-width still overrides it.
An explicit min-width:auto is now a cascade winner.

Size distribution happens before text reflow: the solver passes each resolved
main size to the same line builder used for output. The resulting line count
and height participate in cross sizing, stretch and first-baseline alignment.
It computes into private storage and does not commit a frame on refusal.

The CSS Overflow pair is computed jointly: a scrollable value turns visible
on the opposite axis into auto, but remains independent of clip. This matches
the current CSS Overflow Level 3 editor's draft and the pinned Chromium.
On the flex main axis, visible and clip keep the content-based minimum; auto
and hidden use zero for the automatic minimum. Accept non-visible overflow only for a direct leaf in an admitted
horizontal flex row when no scrollbar or clipping implementation is needed.
Nonempty leaves require the pinned Ahem font provider's ink-cell proof, and
the final line scan must fit. Forced scrollbars, out-of-box ink and non-leaf
overflow policies are not supported.

The authored proof independently constructs painted rectangular references for
known widths and Ahem glyph rows. It records native and Chromium reftest
relations and exact RGB hashes without contributing to the official WPT count.
Use the integrated --with-emergency-wrap profile to distinguish
overflow-wrap:break-word (constrained reflow only) from anywhere
(affects the intrinsic minimum), and to verify opposite-axis overflow coupling.

Not covered here: replaced elements, transferred aspect-ratio size suggestions,
column item auto minimums, fragmentation, general nested formatting contexts,
nonintegral output x/width, scrollbars, and actual clipping. These limits are
not treated as passes.

References: CSS Flexible Box Layout §4.5 and §9.7–9.8; CSS Overflow §3.1;
CSS Text §5.5. The implementation does not assume that a computed scrollable
value has a visible scrollbar.
