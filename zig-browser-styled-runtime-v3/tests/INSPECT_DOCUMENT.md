# Native parser-backed document inspection

The styled browser CLI supports a read-only result over HTML passed on stdin:

```sh
zig-styled-browser inspect-document inert < input.html
zig-styled-browser inspect-document inline-dom < input.html
zig-styled-browser inspect-document inline-writes < input.html
```

Normal paint/navigation invocations are unchanged. This is not a rendered
frame, a local browser session, or a full JavaScript environment. There is no
network or local resource authority, events, timers, persistent state or
script-loader fallback.

* `inert`: HTML scripting disabled. The parser does not execute scripts.
* `inline-dom`: one admitted classic inline script can query or mutate the
  current parser-owned tree, including real stable element references, live
  tag collections, attributes, removal, and document reparenting. The rest
  of the HTML continues through that same parser. No document writes.
* `inline-writes`: primitive `write`/`writeln` input is inserted into the
  tokenizer at its real insertion point; no DOM lookup or cross-script realm.
  Parser-generated classic scripts are subject to the same budgets.

The result includes the exact submitted byte SHA-256, active capability,
document compatibility mode, doctype, and ordered inspected rows. DOM values
can differ from source: a changed attribute drops its original value span.
No output is committed after unsupported parsing, editing, execution, or
resource scheduling. Refusal returns nonzero with a diagnostic on stderr.
The input limit is 64KiB, depth128, and the document has at most4096 nodes;
the existing independent VM, mutation, and insertion budgets also apply.
Inspecting a URL requires the caller to retrieve its source separately.

For exact WPT originals (all six were already credited in the separate tree
inventory; this is product reachability, not score movement):

```sh
python3 zig-browser-styled-runtime-v3/tests/inspect_document.py \
  --native zig-browser-styled-runtime-v3/zig-out/bin/zig-styled-browser \
  --wpt /path/to/wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32 --output report.json
```
