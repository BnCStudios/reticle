# Bounded HTML fragment parsing

The pure Zig browser tree builder has a separate fragment entry point. It
produces the same detailed element, text, namespace, source-span and ordered
attribute projection as `parseDom`, without exposing its synthetic context
root. The source stays caller-owned and retained string data shares the
caller's arena. Document entry points and the live stable runtime are not
switched to fragment parsing.

```sh
printf '<td>one<td>two' | zig-out/bin/zig-html-tree snapshot-fragment html tbody
printf '&amp;</textarea><b>' | zig-out/bin/zig-html-tree snapshot-fragment html textarea
```

Fragment insertion starts from the supplied HTML/SVG/MathML context. That
changes table structure, foreign integration points, and initial text state
(RCDATA/raw text/plaintext). The context cannot be popped by source tokens.
The parser does not execute scripts, create browsing contexts, fetch anything,
or perform live DOM insertion. Context attributes, ancestor-aware form
pointers, declarative shadow roots, nested template content projection,
comments/doctype rows, HTML parsing errors, and general DOM APIs are outside
this slice. A result is not a sanitizer or permission to render untrusted HTML.

The independent fixture adapter inventories all pinned WPT `.dat` fragment
records, checks every source blob against the Git tree, and runs only the
inert allowlist. The installed Chromium's detached-context `innerHTML`
output and Zig's actual `snapshot-fragment` output are scored independently
against upstream expectations. Neither score replaces the unchanged
document-mode denominator. The upstream suite itself is not executed.

See the [WHATWG fragment parsing algorithm](https://html.spec.whatwg.org/multipage/parsing.html#parsing-html-fragments).
Reproduce with `zig build audit install -Doptimize=ReleaseSafe` in this
package, then use
`../zig-browser-compliance-v5/standards/wide_html_fragments_v16.py`
with the new executable, pinned Chromium and exact WPT source metadata and
files. A nonzero parity status preserves the per-fixture JSON; mismatches
remain visible rather than being silently excluded. The
`--allow-reference-splits` option still returns nonzero for any miss
against both references, and leaves the exact disputed case IDs in the
report.

## Checkpoint 16 result

The pinned inventory contains **206 fragment records**. Of the **174**
eligible detached, inert fragment cases, Zig matches **174/174** upstream
expectations and **172/174** Chromium observations. On all 172 cases where
both references agree, Zig matches both. The two disagreements are
`template.dat:0120` (nested forms) and `template.dat:0124` (content after a
form end tag). Zig matches the fixture expectations for both; Chromium's
different results are recorded independently. The 32 other records remain
excluded (11 marked unsafe, 15 outside the tag allowlist, four resource or
active-markup checks, and two excluded contexts). These are not full HTML
or DOM conformance scores.
