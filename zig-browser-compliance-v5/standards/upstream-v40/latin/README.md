# Visible Latin page replay

Use the v38 owned linked-case helper and pinned Chromium/fonts:

```sh
python page_replay.py --linked-proof ../../wide-conformance-v38/visual/linked_proof.py \
  --native /path/to/zig-styled-browser --chromium /path/to/chrome-headless-shell \
  --output /tmp/latin-proof
```

The harness checks two visible pages against the reference and verifies the
exact glyph IDs emitted for all 12 non-ASCII placements. It retains both
screenshots and reports masked ink differences instead of asserting pixel
parity. Decomposed combining text, bidi formatting, and Greek are native
fail-closed probes. The implementation uses direct, unshaped glyphs in a
trusted explicit font profile; it does not perform normalization, kerning,
Unicode wrapping, bidi layout, or general glyph fallback. Label offsets are
normalized UTF-8 bytes, with no paint records on continuation bytes.
