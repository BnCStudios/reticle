# GBK / GB18030 complete-input decoder

The shared native decoder is based on the WHATWG Encoding Standard's GB18030
decoder, which also defines GBK decoding. It uses the exact byte-pair and range
indices from the existing pinned WHATWG revision, with independent Git blob
and byte SHA checks during acquisition. The generated native table retains the
WHATWG copyright/BSD-3-Clause attribution used by the existing Encoding data.
No production dependency or locale lookup is added.

The narrow source change wires the decoder into real complete-input HTML byte
decoding for both labels while retaining BOM/transport/meta precedence and
configured replacement, fatal and output-budget behavior. It is not a GBK or
GB18030 encoder, a streaming API, a full browser TextDecoder implementation, or
a CJK text rendering claim.

The proof records untouched WPT decoder source and its existing ranges helper
under pinned sandboxed Chromium, reconstructs 550 + 82 original assertions
without writing expected output into native code, and compares both browser
output and stated expectations to the native complete-buffer decoder. The
separate dense oracle covers all 23,940 GBK/GB18030 two-byte values for each
browser label; both labels have identical reference bytes and one native cursor.
The actual HTML ingress test covers transport, in-document charset, ordinary
Chinese, a supplementary scalar and exact error boundaries. All 20 ReleaseSafe
native tests passed; no mismatches in these cohorts.

Use generate-index.py with caller-supplied official index files, then
capture-reference.py with the existing pinned Chromium and WPT directories.
native-replay.py verifies all detached oracle pins, copies only necessary source
and witnesses to a temporary directory, runs the native tests, and removes the
stage on exit. See --help for each path argument. This proof is not a count of
entire WPT originals in production browser scope; no original site credit.
