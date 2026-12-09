# Next inert HTML parser wave: literal NUL in HTML data

The tokenizer emits literal NUL character tokens in data. Applying the HTML
namespace tree-construction rules now drops those tokens in ordinary HTML data,
including when the current SVG/MathML integration point is processed as HTML.
Foreign insertion still emits U+FFFD for a literal NUL but does not count that
token as a non-space character for frameset eligibility. The change does not
alter RCDATA, rawtext, script, plaintext, attribute decoding, or numeric
references. In particular, dropping NUL during decoding instead of filtering
bytes first guarantees no new character reference crosses it. See
[HTML in-body](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inbody)
and [foreign content](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inforeign).

The plaintext-specific lane rechecked both exact pinned original WPT Git blobs
at `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`; the file name is not a safety
decision. It passes original bytes to a fresh nonce-pinned, default-deny
Chromium wrapper only after the input and fragment context pass an independent
closed grammar. The wrapper decodes escaped JSON and parses in a detached
document, never inserts test nodes into the host, and does not run test
script. The narrow grammar forbids arbitrary attributes, requests, script
and active markup. The `annotation-xml` encoding needed for genuine integration
points is a sole explicit attribute admission. Script and style contexts are
excluded even for text-only fixture bytes. No live API, browsing, loading or
scripting-enabled compliance is claimed.

The expanded adapter compared 52 of 54 records. **47 pass both the official
expected tree and Chromium**, versus 24 on the exact predecessor engine.
The 23 causal wins cover null-only text, HTML/foreign integration, table
fostering and frameset eligibility. Five Chromium/upstream differences and
two context refusals are uncredited. This is not a full HTML parser score:
each earlier lane retains its existing projection limitations.

The separate released union keeps all **1,763** predecessor IDs (full fresh
replay, same sources) and reaches **1,810/1,973 (91.74%)**, up 47 unique pinned
inert tree cases: **23 parser fixes and 24 newly measured existing passes**.
ReleaseSafe 48/48; admission tests 3/3 including 22 rejected probes and six
positive probes. No extra runtime dependencies.

Patch targets the v62 production parser blob
`ec44621de7daf95454fff64bb730a7f5bcecca5b`. Candidate Zig source blobs are
`51b1449892758182d5b5cb10045695aa6f94b151` (browser tree) and
`99af762fc4e8a143f07088d0ba6af7427ccf26f0` (character decoder). Candidate
normal parser and document diagnostic compile the same production module.
`release-html-plaintext.json` binds exact binary, fixture and report identities.

Reproduce from the checkpoint tree using compatible Zig 0.17.1 and its existing
HTML modules, with Chromium Headless Shell 158.0.8127.107 and the pinned WPT Git
inventory plus source. See `plaintext_inert_wpt.py --help` (place the adapters in
the standard release layout) and replay the prior four adapters. Seal after
deterministic `gzip -n` compression of the regenerated reports.
