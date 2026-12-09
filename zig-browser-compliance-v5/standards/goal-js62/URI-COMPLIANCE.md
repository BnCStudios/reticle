# URI global intrinsics (Zig, no library dependency)

Patch `uri-globals.patch` is based on the released v61 VM blob
`3809867c07e16bdbd5e512d6891b1a6ada69522c`. It adds actual URI evaluation
for encodeURI, encodeURIComponent, decodeURI and decodeURIComponent, and
Annex B escape/unescape. The codec preserves decodeURI's original percent
spelling for reserved bytes, strictly validates percent-encoded UTF-8,
propagates a real URIError, and distinguishes legal JS lone UTF-16
surrogates from invalid URI encoding. Compatibility escape/unescape
operate on UTF-16 code units, leave malformed escapes untranslated, and
canonicalize joined surrogate pairs. Calls use genuine first-class native
function refs and bounded ordinary string-hint coercion, including
ordered getters/calls on ordinary values and catchable user exceptions.
The functions have descriptor-backed length/name and are nonconstructible.
No global object shape, Symbol/Proxy generality, or unbounded VM capacity
is claimed.

The exact Zig candidate is SHA-256
`949f16e8289cbc9482a4f3cf300f71b3c1f9f1e3e97bee1c61d81018f78aeeae`,
using the unchanged v61 `standards/harness.zig` and local release-safe Zig
0.17.1. From the complete 208-file pinned URI/Annex B cohort (416
required execution modes): Chromium passed all 416; the exact v61
native core passed 0 whole files; the candidate passed 99 whole files
(198 executions). Of the 99, 28 have matched positive explicit assertion
counts, 12 verify real own-property descriptors via the archived bounded
native property-helper bridge vs original Chromium helper, and 59
Sputnik originals assert failure by their own conditional Test262Error
guards without a host-call count. Original file bytes are never altered
except the standard strict directive injection per mode. Uncredited:
109 whole files, mostly bounded allocation/work failures with some
unimplemented symbols/global objects and parser operations.

All official 5,384 preceding non-harness files are retained, with no
overlap between URI credit and historical IDs. The exact historical
script replay covered 5,018 raw files (9,976 modes, including 9
previously excluded helper self-tests); a separate exact replay of the
375 official v48 additions covered 748 required modes. Owned raw
Unicode/control differential tests match 237/237 against pinned
Chromium and are not scored. ReleaseSafe: 158 VM/native module tests.

- `uri-pinned-replay.json`: all compared required modes, file hashes,
  both native binaries, exact pinned helper hashes, typed dispositions.
- `replay-uri.py`: read-only use of the pinned Test262 corpus and
  local Chrome for Testing. It does not contact any site or fetch source.
- `prior-5018.json`: original v48 historical replay.
- `prior-v48-added.json`, `replay-v48-added.py`: retained official
  additions, unchanged archived reference observations and exact hashes.
- `uri-differential.json`, `uri-differential.py`: owned cross-engine
  controls with zero conformance score credit.
