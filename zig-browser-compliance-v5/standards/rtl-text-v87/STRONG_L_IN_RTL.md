# Bounded normal-flow RTL placement with a strong L paragraph

CSS `direction` participates in inheritance and overrides known HTML `dir`
hints. The `all` shorthand does not reset it, and selector matching retains
the distinct definition of HTML content direction. The compositor maps
logical text start/end and last-line start/end using the computed local
direction. For a normal-flow fixed/auto width box with non-auto physical
margins, the containing block's RTL direction resolves the occupied width
from the right. Existing automatic margins still resolve normally.

This is deliberately not a bidirectional text engine. The admitted RTL
paragraph has one strong, horizontal ASCII alphabetic L run per segment,
with collapsing spaces. Inline color differences preserve visible source
order; style-driven inline direction changes and HTML inline isolates do
not get approximated. The compositor refuses `dir=auto`, BDI/BDO, Hebrew
or Arabic text, weak digits, punctuation, preserved-space RTL text,
justification and non-normal-flow RTL formatters in this lane. Unsupported
cases publish no frame. Valid LTR sibling paragraphs stay on the earlier
path.

The exact pinned WPT replay uses original files and proves every reference
edge in both the native output and the pinned Chromium reference engine.
The v3 alignment renderer is the baseline, to distinguish new direction
wins from the existing three last-line wins. No raw source is rewritten.
The authored colors make visual source-order reversal observable, including
for Ahem's deliberately identical glyph geometry. Authored cases are not
added to the CSS denominator; the full pinned inventory remains 40,514.
