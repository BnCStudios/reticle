# Maintained upstream HTML tree-construction tests in the Zig profile

The [html5lib-tests repository](https://github.com/html5lib/html5lib-tests)
directs tree-construction users to the maintained
[web-platform-tests parsing corpus](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/html/syntax/parsing/resources).
Take exact source bytes, expectations, license and SHA-256 from
`wpt_tree_manifest.json`, not copies of project-authored examples.

The independent runner loads four of those .dat files from pinned WPT
revision `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. It checks native
`snapshot-dom` and actual sandboxed Chromium 158.0.8127.107 against
the upstream expected element/text tree, parent indices, attributes and
namespaces. Attribute order is normalized only because the upstream
serialization sorts it. Doctype/comment/processing nodes, source spans,
parse-error diagnostics, script-on mode and fragment parsing are not
compared here. The Chrome loader parses vetted markup in an inert DOM;
it does not navigate to the source contents or execute their scripts.
This is a test-only data adapter, not the official WPT runner. The latter
remains blocked by this host's IPC restrictions (see OFFICIAL_WPT_V7.md).

| Upstream file | Compared | Initially matched | After in-body fix |
|---|---:|---:|---:|
| adoption01.dat | 17 | 5 | 5 |
| blocks.dat | 48 | 39 | 48 |
| entities02.dat | 26 | 26 | 26 |
| tables01.dat | 19 | 15 | 15 |
| **Total** | **110** | **85** | **94** |

There are **111** source fixtures and one explicit out-of-scope
case. Chromium matched all 110 enrolled upstream projected expectations;
Zig has 16 measured differences (12 formatting adoption, four table
cases). There are no skipped results inside the enrolled comparison scope.
The generic [HTML in-body block-start rule](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inbody)
closed nine discrepancies without changing inputs. The existing 230
Chromium cases and 20 attribute cases were unchanged and all passed.
The separate HTML follow-up stayed 40/40. Do not merge these denominators.

Run from the Zig test-profile directory with Zig 0.17.1 and the trusted
pinned local browser:

    zig build test-wpt-tree -Dchromium=/path/to/chrome-headless-shell

The new lane is separate from the existing test-profile baseline; it
**fails** while measured differences remain and writes the report under
`zig-out/parity/wpt-tree/`. Old and new observations are captured in
`wpt-tree-before-v9.json`, `wpt-tree-pilot.json`, and
`wpt-tree-v9-comparison.json`.

WPT remains the source for parser, CSS and browser behavior fixtures;
[Test262](https://github.com/tc39/test262) remains the independent
JavaScript-language suite. Chromium is the cross-engine comparison
reference. A browser automation driver is not itself a standards suite.
Next use the adoption-agency and table families to direct specific parser
repairs, then expand context fragments, templates, and the scored nodes
and modes. Native browser code remains Zig. No new production dependencies.
