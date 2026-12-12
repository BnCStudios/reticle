# Isolated Cyrillic on the pinned, static HTML byte path

This gate covers one complete authored paragraph with a single left-to-right
Cyrillic base letter in the exact pinned upright Noto Sans Regular face at
16 CSS px. The renderer validates the font's active Cyrillic lookup paths
before it uses the real glyph and outline. It does not fall back to Latin,
transliterate, or bypass shaping.

## Measured results

- **5/13 authored cases render; 8/13 deliberately refuse.** Before this fix
  all 13 decoded but refused. The original raw Windows-1251 byte now paints
  ж (U+0436) using the pinned face's glyph 463. UTF-8, Russian and Serbian
  cases are checked independently. The 100 px right-aligned case matches
  Chromium's 12.015625 px advance (769 px64).
- The retained refusals include both forms of б with a possible
  language-dependent glyph, a kerned pair, two mark cases, mixed and
  cross-element text, and RTL. No WPT pass counts, HTML tree score,
  screenshot parity, or full text shaping claim is added.
- The earlier unqualified, non-fixed transport source still refuses. The
  fixed profile with the exact named face is the **one new** intentional
  outcome in the optional transport regression: the same decoded bytes
  go from UnsupportedText to a native glyph. The original transport
  authorities and 22 original WPT decoder observations are unchanged.

Run the true shipping HTML bytes/certification/fixed-frame interfaces under
an 8 MiB hard and soft stack against localhost. The baseline must include
the earlier charset fix, but not isolated Cyrillic:

    python cyrillic_native_gate.py --baseline /path/to/charset-only/zig-styled-browser --candidate /path/to/isolated-cyrillic/zig-styled-browser

The gate verifies the response digest, decoded byte identity, named pinned
glyph, glyph placement, and zero output for held cases. Reproduce the
Chromium observations with the same fixtures and local pinned face:

    python cyrillic_frame_reference.py --chrome /path/to/chrome-headless-shell

Only the test uses Playwright; the Zig path adds no runtime dependencies.

Optional transport check from the adjacent native-html-http-charset
directory:

    python transport-controls.py --baseline /path/to/pre-charset/zig-styled-browser --candidate /path/to/isolated-cyrillic/zig-styled-browser --cyrl-charset-baseline /path/to/charset-only/zig-styled-browser

The optional baseline already selects Windows-1251 correctly, so this
comparison isolates the paint change from the earlier decoding fixes.
