# Native CSS last-line alignment, justification and line fragmentation

The native Zig cascade now retains and inherits `text-align-last` independently
of `text-align`. Auto keeps ordinary alignment except that a justified paragraph
ends at start. A line ending at an actual mandatory break and the final line
of its paragraph get the last-line override; wrapping at a soft opportunity
does not. The main parser accepts `text-align: justify` and drops the invalid
`text-align: auto` without taking a cascade slot.

The integer and subpixel glyph positions come from the same measured native
line. On the existing certified homogeneous collapsed LTR ASCII path, 
justification apportions extra width across word spaces from a shared total.
Unsupported RTL, mixed justification typography, CJK, and preserved-space
justification are not approximated with this expansion.

The same result revealed an older missing layout operation: a breakable text
child of a multicol container had been treated as a rigid child box. For a
sole transparent child with matched tight cell glyph metrics, no independent
decorations, sizes, insets, or actions, the native layout now partitions its
actual line boxes across the measured columns. The child carries its own
widow/orphan constraints; the columning code still refuses capacities it
cannot model rather than forging a continuation. End-of-paragraph alignment
applies once across the real continuation sequence, not once per column.

## Evidence

- `replay.py` preflights 88 complete closed pinned WPT reftest IDs and checks
  every original reference edge for a credited ID. Test and reference are
  not rewritten. Chromium's pinned binary, the local font identities, and
  the Git blobs are verified. Candidate relationships are independently
  checked in Zig and Chromium; a v86 pass cannot be counted as a new win.
- `controls.py` exercises authored full-frame Ahem comparisons with exact RGB.
  It varies soft vs mandatory boundaries, final alignment, inheritance,
  explicit reset, variable substitution, invalid fallback, justification
  with no opportunities, and two/three-column continuations. These authored
  cases are not part of the WPT denominator.
- Published CLI is the bounded trusted first-frame profile. Glyph outlines
  remain real checked local font data, not approximations or placeholders.
  Inkscape is used only to rasterize candidate SVG for the replay, not as a
  runtime engine dependency. The CSS renderer still does not claim general
  bidi, CSS text shaping, animated text, or all fragmentation behavior.

Reports use the full pinned CSS denominator of 40,514, not only this local
88-test roster. No real-site render claim is made from these comparisons.
