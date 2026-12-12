# One opt-in classic-script fixture resource

In addition to the existing local journey roster and separately granted parent
link, the host can pin **one** external script for the initial document:

```
--owned-classic-script /docs/app.js SHA256 EXACT_BYTES
```

The initial route still uses the existing `--owned-inline-route` slot. The
new option switches that slot from inline-only to external-only, and never
applies to static routes. No option means no new fetch. The host supplies
the same loopback port and a literal, absolute path disjoint from every HTML
and stylesheet route, a 32-byte digest in hex, and a size from 1 through
8,192 bytes. At roster validation, duplicate entries, path collisions,
reserved routes, out-of-range sizes and malformed digests fail before any
request. This is trusted caller input, not a permission inferred from a URL.

After the pinned HTML and CSS pass, require the existing small document
profile and one final classic script in the literal form
`<script src="app.js"></script>` (or another allowed path). The normal
relative-path resolver must reach exactly the pinned path. The host does not
send a script request until the entire DOM is admitted. Only an exact-length
200 response with one `text/javascript` Content-Type, one Content-Length,
no encoding, transfer coding or partial content, and valid BOM-free UTF-8
can enter the realm constructor. The realm checks the host digest before
evaluating that response and retains its own bytes. No script injection,
preinstalled listener, free network loading, modules, or general browser
scripting is implied.

`trace-owned-parent-journey` compares the unchanged schema-2 external case
against pinned Chrome through the shipping executable, including both visits
to the script, observation of the startup label, click, parent-relative link
and Back/Forward. Compare each visit's exact request multiplicity: document
first, then CSS and script in either observed Chromium sibling order. The
native order remains CSS before script; raw orders are retained. Separate local controls cover mismatches, default inert
behavior and a same-length changed script on Back, keeping the current
frame intact and allowing retry with the original bytes. The older
`trace-owned-inline-journey` still proves the external document cannot fetch
the script with only the HTML and CSS pins. The **default** product trace
deliberately continues to diverge on the script request. No website or
standards-suite credit.
