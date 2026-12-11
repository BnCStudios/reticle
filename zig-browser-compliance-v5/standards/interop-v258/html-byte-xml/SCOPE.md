# Legacy XML-shaped HTML byte prescan

This implements the two beginning-of-stream byte hints in [the WHATWG HTML
encoding prescan](https://html.spec.whatwg.org/multipage/parsing.html#prescan-a-byte-stream-to-determine-its-encoding):
recognize either exact BOMless UTF-16 `<?x` signature, and look for the
bounded legacy XML-shaped charset fallback only if the ordinary HTML
meta scan found nothing. The regular BOM and supplied supported transport
encoding still outrank these hints. The XML-shaped ASCII label spelling
UTF-16 resolves to UTF-8 as the specification requires, not the BOMless
binary path. No XML document mode, DTD processing, protocol, timers,
networking, or navigation behavior is added.

The capture oracle uses two unmodified pinned WPT parent files and their
exact 87 static child responses. It checks observed Chromium character
encoding only; the native comparison calls the existing whole-document
byte-decoding API under matching charset headers and fallback. Parent
JavaScript/iframe semantics, graph execution, and the dynamic streamed
`xmldecl-3` parent are excluded. The existing 1024-byte input prescan
bound is unchanged. Any mismatch outside it is explicitly held, not
counted as a whole WPT original passed.

Both verification scripts accept caller-supplied paths. The native runner
checks a pin over the independent Chromium receipt and over every source
body, stages sources and fixtures only in a temp directory, then cleans
it on exit. No third-party HTML or stylesheet bodies are distributed with
this proof.

## Verified boundary

Pinned Chromium matched the declared encoding of all 87 static children.
Native byte-match counts improved from 36/87 to 81/87 with zero regressions,
and 20/20 candidate native tests passed. Four intentionally held
`kilobyte-plus-one-*` children place the terminating `>` at index 1024,
outside the unchanged bounded prefix. The other two holds, `replacement.htm`
and `replacement-trail.htm`, require the currently separate unimplemented
replacement decoder. The candidate neither aliases replacement to a legacy
decoder nor reclassifies these held cases as passed.
