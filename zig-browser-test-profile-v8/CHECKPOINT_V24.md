# Checkpoint 24: linked stylesheet loading

The Zig loopback loader now resolves a stylesheet against the document's
logical path. Root-relative sheets keep their root path; a relative href
resolves from the document directory. It still cannot follow redirects,
arbitrary public origins, queries, encoded path escapes, or cross-origin
stylesheet policy. The default document path is still `/fixture`.

An authored integrity attribute is checked against the exact delivered
CSS bytes before decoding or parsing. The same-origin profile supports
SHA-256, SHA-384, and SHA-512. A match in the strongest supported
family is required when more than one family is specified. Unsupported-only
or empty metadata fails closed in Zig; Chromium can treat those as no
integrity metadata. The integrity check is not a license to fetch outside
the existing loopback capability. See the [W3C SRI specification](https://www.w3.org/TR/sri/#does-response-match-metadatalist).

Raw admission increased to **256 KiB aggregate** for the trusted loader;
the compiler's existing cascade limits remain independent. The host
reuses a lazily allocated bounded buffer off-stack. CSS is admitted and
verified before the compiler sees it, in original order. A failure
publishes no partial snapshot and preserves the caller's existing frame.
The response's leading UTF-8 CSS encoding declaration can be removed
after integrity verification without rewriting the delivered bytes.

## Exact Bootstrap replay

Both original linked responses are now requested at their exact document
paths, **232,360 + 639 = 232,999 CSS bytes**. The main stylesheet's
authored SHA-384 digest was verified. The original HTML and stylesheet
bytes in the frozen fixture were not edited. Both engines use those
same bytes with no external fallback and no execution of page scripts.
Chromium retains the original site origin; Zig uses a loopback transport
with the same path structure.

Pinned Chromium's scripts-off output was repeatable. Zig moved past
linked resource admission and returned `UnsupportedMedia` from the CSS
compiler. The earliest media clause in the verified primary stylesheet,
`(prefers-reduced-motion:no-preference)`, reproduced the unsupported
behavior in isolation; a viewport-media control applied successfully in
both engines. Still no native site frame or screenshots. No claim is
made that the next media fix alone will make Bootstrap render.

## Tests

The isolated differential compares *whether styles apply*, not whether
an unstyled page can paint after failure. The 12 substantive Chromium
comparisons cover good SHA-2, altered bytes, strongest-family order, and
multiple candidates in the strongest family. Additional characterization
explicitly records intentional profile differences. The loopback suite
covers relative resolution, integrity across the UTF-8 preamble, exact
aggregate cap and +1, failure before publication, and existing resource
limits. Tests can be reproduced from the scripts in
`zig-browser-compliance-v5/standards/linked-css-v24/`. The public
Dashboard bodies and Chromium reference images are not copied into this
source archive. No new production dependency.
