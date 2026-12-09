# Inert HTML input insertion

The browser tree now closes an authored in-scope select before inserting an
input control, so markup after the control resumes in the containing context.
When an input is encountered in table insertion, a case-insensitive exact
hidden type stays in the table; other types use foster placement ahead of the
table. First-wins attributes, entity decoding, and exact whitespace semantics
are preserved. Controls already inside a table cell stay inside the cell.

The detached select fragment case remains a reference difference. The live
HTML Standard and `tests_innerHTML_1.dat:0076` expect the token ignored;
pinned Chromium 158 retains the input and continues processing the synthetic
select context. Zig matches the pinned Chromium target here. A source select
inside another fragment context still closes normally.

The separate replay inventories all 62 verified WPT `.dat` blobs and admits
only fixtures with inert input start tags and a closed `type`/`name`
attribute grammar. This does not admit image inputs, handlers, URLs,
submission, scripting, or fetches. It compares data only, not the upstream
test scripts or interactive control behavior.

Run `input_mode_wpt.py --help` for the exact paths expected by the replay.
The older document and fragment reports are still separate: 1,109/1,767
document fixtures compared (658 outside), and 174/206 fragment fixtures
compared (32 outside). Counts are not full HTML conformance.

Reference: [WHATWG tree construction](https://html.spec.whatwg.org/multipage/parsing.html#tree-construction).

Results: pinned documents 13/18 → 18/18 against both references; independent
document holdouts 4/11 → 11/11 and fragment holdouts 2/3 → 3/3 against
Chromium. The separate pinned fragment case matches Chromium and remains an
upstream disagreement, not an upstream pass.
