# Inert HTML comment observer

`parseDomIncludingComments` exposes real comment nodes to a standalone
diagnostic observer. It preserves document-level placement before and after
the HTML element, insertion within the head/body/table/foreign tree, literal
character-reference spellings, and inert template-fragment edges. Invalid
missing-name end tags remain ignored. Normal rendering and earlier CLI
schemas do not retain comments.

The parser no longer implicitly opens a head for an ignored pre-head end
tag. The tokenizer also drops only the pending delimiter on an unclosed
comment at EOF; extra prior dashes remain data, and bogus comments do not
use that trimming rule. Diagnostic capture normalizes CR/CRLF and replaces
NUL as required for comment values.

The replay verifies all 62 pinned WPT parser fixture blobs. It enrolls the
entire 16-case `comments01.dat` family and 85 other inert document records
whose expected tree serializes a comment. The other 30 identified records
are reported as excluded; no resource-capable fixtures or upstream scripts
are executed. Chromium and upstream agree on all 101 admitted comment
trees. Zig matches 100/101, including 16/16 for the dedicated family, and
16/16 authored Chromium holdouts. The v35 observer did not emit comments:
its zero WPT matches measure missing observability, not zero underlying HTML
tree correctness. With observation enabled but before the two parser fixes,
the broader lane matched 82/85.

The remaining difference, `processing-instructions.dat:0006`, is a real
processing instruction recognized by pinned Chromium and serialized by the
upstream expectation. Zig still produces an extra bogus comment for it.
This report records Chromium's node type and target separately and does not
claim processing-instruction, doctype, or live DOM coverage.

Build `src/comment_oracle_v36.zig` like the existing template oracle, using
`--dep dom` and the pinned Zig compiler. Call `comment_wpt.py --help` for
replay arguments (`--baseline` takes the existing v35 template observer,
`--candidate` takes the new comment observer). The older snapshots and
profiles are tested independently with their unchanged denominators.

Reference: [WHATWG HTML parsing states](https://html.spec.whatwg.org/multipage/parsing.html#comment-end-state).
