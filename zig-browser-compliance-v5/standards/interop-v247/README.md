# v247: Japanese byte ingestion, Grid setters, and ordinary array results

Shift_JIS and EUC-JP now decode natively in the complete-input HTML
pipeline, using pinned [WHATWG encoding indexes](https://github.com/whatwg/encoding/tree/45c90d7e46727d282aaf7794fbae60973831749b)
and no production dependency. This includes JIS0212, private-use Windows
Shift_JIS mappings, malformed input, and strict-versus-replacement mode.
The 197,122-case reference covers all empty, one- and two-byte inputs for
both encodings and all three-byte EUC auxiliary prefixes. All cases agree
with pinned Chromium in both output and fatal-error behavior. Actual
loopback HTTP controls pass transport, meta, and BOM precedence; decoded
Japanese glyph paint is still held in this profile. No new HTML tree or
web API conformance claim.

Run `chromium-byte-oracle.py CHROMIUM OUT` and `replay-decoder.py HTML_SRC
OUT/byte-vectors.bin ZIG` to rebuild and compare the byte vectors locally.
Use `japanese-http-replay.py RENDERER CHROMIUM OUT.json` for actual HTTP
size/provenance gates and the explicit glyph-paint refusal.
`generate-jis-index.py SOURCE_DIR OUTPUT --zig ZIG` rebuilds the tables
from exact upstream text files supplied by the caller.

Two unchanged Grid declaration WPT originals match all 91 assertions.
The native state retains typed longhands and refuses an oversized expanded
transaction atomically without changing the independent specified grammar.
To reproduce the state probe, copy `css-grid/grid_shorthand_probe.zig`
into a scratch copy of the style source directory and compile ReleaseSafe.
Then pass it, the pinned corpus, prior CSS ledger and Chromium oracle to
`css-grid/verify-grid-setters.py`. See the scoped receipts in that folder.

Ordinary Array species and Array.from now call represented constructors
and write to the actual returned objects, including authored aliases and
catchable write failures. This adds 18 original Test262 tests without
changing 19,486 previous modes. Out-of-scope exotic/realm paths still hold.

Native SVG layout preserves actual positioned owner axes before geometry
is flattened. The separate module-roster and square opaque background
labs do not grant execution, rounded paint or original-site readiness.
The frozen scripts-off archive remains one native frame out of ten.
