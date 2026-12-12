# Static form-owner observation

The tree builder now retains its own parser-time form pointer on the admitted
built-in form controls. This is independent of the final DOM ancestry, so a
control outside a badly nested form can be associated by a document parser
without becoming its descendant. The separate bounded form projection also
resolves ordinary ancestor ownership and connected first-match ID association.
An explicit unresolved or shadowed ID in a document does not silently fall
back to the ancestor form. Form lookups do not cross into template contents.

Use the same inert tree builder through an explicit route:

* `snapshot-form-owners navigable`: a static document in a navigable; uses
  the parser pointer where it applies.
* `snapshot-form-owners dom-parser`: Chrome's inert DOMParser behavior;
  omits the dislocated parser pointer, but keeps ordinary owner resolution.
* `snapshot-form-owners detached-fragment html div` (or `template`): standalone
  disconnected innerHTML. No external host form ancestry is supplied.

Rows and owner indexes belong to one projection. This doesn't run scripts,
model mutation and reassociation, attach a fragment, enable custom elements,
submit forms, expose a web API, or authorize a request. Legacy tree schemas
are unchanged.

Run from repository root with Zig 0.17.1, Playwright, Chrome Headless Shell
158.0.8127.107 and the unchanged WPT checkout at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`:

```sh
(cd zig-browser-html-oracle-v6 && zig build -Doptimize=ReleaseSafe)
python3 zig-browser-html-oracle-v6/tests/form_owner_oracle.py \
  --native zig-browser-html-oracle-v6/zig-out/bin/zig-html-tree \
  --chromium "$CHROME" --wpt "$WPT" --out form-owner-result.json
```

This independently executes three unchanged WPT HTML harness pages in
sandboxed Chromium with only pinned loopback resources, then supplies the
exact literal MARKUP and authored controls to native Zig and Chrome's three
document/fragment APIs. All 342 native comparisons match Chrome. The WPT
HTML/JavaScript harness pages are **not** executed by Zig: their live events
and connected fragment host context aren't modeled by this projection.
The exact Chrome build passes three of four owner-001 assertions, differing
on DOMParser ownership; it fails both template-context form-pointer
assertions. Neither those differences nor authored probes add standards
credit. Separately, 1,956 prior credited commands retained byte-identical
outputs. No navigation, real page render, or interaction claim.

[HTML Standard: create an element for a token](https://html.spec.whatwg.org/multipage/parsing.html#create-an-element-for-the-token).
