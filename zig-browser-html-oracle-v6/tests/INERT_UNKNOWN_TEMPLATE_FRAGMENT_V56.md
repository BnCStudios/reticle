# Inert unknown names and template fragments (v56)

A detached HTML fragment whose context is a template now starts in the
template insertion mode. The synthetic root stays protected against
a closing tag. Template-column mode keeps ASCII whitespace throughout
decoded character chunks, including whitespace from references; a non-space
does not erase whitespace later in the chunk. A separate
`snapshot-fragment-template-contents` command observes nested template
contents without exposing them in normal snapshots. An SVG template
continues to have ordinary SVG children. There are no new fetches,
execution, declarative shadow roots, or live template activation.

The supplementary tree replay verifies the Git blob identities of all
62 pinned WPT parser fixture files (1,973 cases). Among 53 compared
originals with inert unknown names or template fragment contexts,
50 agree between upstream, native Zig, and Chromium. Three references
split (one search case and two template form cases); Zig agrees with
the upstream tree for all three. One relevant original was excluded by
the active/resource guard. The only admitted form controls use the
existing bounded input grammar. Reference documents are detached under
a deny-by-default CSP. Tests compare parser output, not execution or
web API conformance.

`template.dat:0116` now observes actual inert nested content. Nine
independent controls pass versus three on the prior projection, including
synthetic-root protection, virtual columns/rows/cells, and namespace
separation. The baseline lacks the expanded diagnostic projection;
this comparison is not a 6-case standards-score gain. All original
document (1,109 eligible), fragment (174 eligible), and document-template
(110 eligible) profiles retain their prior results. The 46 ReleaseSafe
unit tests pass. In the three rerun replay sets (frozen documents, frozen
fragments and this supplementary set), the union of exact cases where
all three references agree is 1,326 out of the 1,973 pinned tree cases.
The union counts `template.dat:0118` once. The frozen document score
itself remains 1,105/1,973. Other earlier specialized profiles are not
part of this specific union; it is not a full HTML-compliance score.

Build the normal HTML oracle (`main.zig`) from checkpoints 55 and 56
and the template oracle (`template_oracle_v35.zig`) from checkpoint 56,
with the same compiler and settings. For example, run from an unpacked
checkpoint root:

```sh
zig build-exe -O ReleaseSafe --dep dom \
  -Mroot=zig-browser-html-oracle-v6/src/main.zig \
  -Mdom=zig-headless/src/dom.zig -femit-bin=zig-html-tree
zig build-exe -O ReleaseSafe --dep dom \
  -Mroot=zig-browser-html-oracle-v6/src/template_oracle_v35.zig \
  -Mdom=zig-headless/src/dom.zig -femit-bin=zig-template-tree
```

See `unknown_wpt.py --help` for the exact-source replay. Use the pinned
WPT Git metadata directory and extracted WPT fixture root separately,
and Chrome for Testing Headless Shell 158.0.8127.107.

References: [WHATWG fragment parsing](https://html.spec.whatwg.org/multipage/parsing.html#parsing-html-fragments),
[template insertion](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-intemplate),
and [column-group insertion](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-incolgroup).
