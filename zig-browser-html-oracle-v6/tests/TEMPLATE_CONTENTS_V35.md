# Inert template contents

The normal document/fragment and renderer-facing snapshots still keep HTML
template content out of the ordinary child tree. The new opt-in native
`parseDomIncludingTemplateContents` traversal exposes content from the
parser's existing inert storage. A row parented by an HTML template denotes
a child of that template's content DocumentFragment, not an ordinary DOM
child. That edge is implicit; no synthetic element, source span, connected
DOM node, event, resource load, or activation is created. SVG elements named
`template` retain ordinary SVG child relationships.

The parser also retains the insertion mode of each nested HTML template,
restores the outer mode when the inner template closes, makes required
virtual table rows and row groups, and fosters misnested nodes into the
proper template content. Fragment-only columns ignore non-column content,
and a body template prevents an unrelated frameset from replacing the
page. A table inside a template keeps its inert form placement without
modifying the document's form pointer.

The complete pin has 62 verified parser fixture blobs and 1,973 records.
126 contain a literal template start. 110 inert document records are
compared; 13 active/resource-capable, 2 unapproved-tag, and 1 fragment
record remain unrun by this adapter. All 110 compared cases previously had
the disposition `excluded_tree_projection` in the frozen document adapter.
The upstream tests themselves are not executed. Comments, doctypes, live
insertion/activation, declarative shadow roots, and fragment-context
template-content projection are outside the profile.

The diagnostic baseline is checkpoint 34 plus the exact
`template-projection-baseline.patch`, so the only baseline addition is a
way to observe the old internal tree. Under the same observer, pinned Zig
moves **90/110 to 110/110** against upstream and Chromium; independent
author controls move **6/10 to 10/10** against Chromium. The normal
document and fragment profiles are run independently, without adding
these cases to their frozen denominators.

To reproduce, apply the patch from the prior HTML module directory and
copy `src/template_oracle_v35.zig` into that directory's `src`. Build
both copies of the observer as separate executables, e.g. from each
workspace root:

```sh
zig build-exe -O ReleaseSafe -mcpu baseline --dep dom \
  -Mroot=zig-browser-html-oracle-v6/src/template_oracle_v35.zig \
  -Mdom=zig-headless/src/dom.zig -femit-bin=template-oracle
python -B zig-browser-html-oracle-v6/tests/template_contents_wpt.py --help
```

Reference: [WHATWG template insertion mode](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-intemplate).
