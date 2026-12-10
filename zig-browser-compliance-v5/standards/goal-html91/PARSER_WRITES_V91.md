# Offline parser-inserted writes

The HTML oracle now accepts `snapshot-parser-writes` as an explicit
profile, with the native JS VM and exactly two host functions:
`document.write` and `document.writeln` for string arguments. It does
not load resources, run event attributes, emulate a DOM host, or modify
the scripting behavior of default browser modes.

The HTML builder invokes its optional writer at the genuine end token of
a parser-inserted HTML script, not in an inert template. Staged writes are
spliced at the scanner cursor in the same input stream: open elements,
table insertion mode, nested scripts, character references, and unfinished
tags carry over to the original suffix. The diagnostic attribute positions
are relative to the expanded stream. A failed call or resource limit does
not publish a partial snapshot.

The VM lane refuses globals and heap effects so scripts cannot observe
cross-script state or depend on general reentrant JS. Other unsupported
cases include scripts with attributes, foreign executable scripts,
nonstring conversion, and unknown host functions. It is not a page
scripting runtime or a sanitizer. The limits are eight scripts,
16 KiB cumulative inserted bytes, the existing whole-document byte bound,
and the existing native VM budgets.

WHATWG HTML: dynamic markup insertion,
https://html.spec.whatwg.org/multipage/dynamic-markup-insertion.html#document.write

The replay verifies exact Git blobs, admits just two audited original WPT
payloads to Chromium (fresh sandboxed contexts, restrictive CSP,
all other URLs blocked), compares all three tree projections, runs
17 Chromium-authored controls and nine native atomic refusals, and
byte-compares all 1,950 previously scored native CLI outputs.
