# Checkpoint 08: a Zig build profile for measured parity

From `zig-browser-test-profile-v8` with Zig 0.17.1 and the existing pinned
dependency cache:

    zig build test-profile -Dchromium=/absolute/path/to/chrome-headless-shell
    zig build test-html-attributes -Dchromium=/absolute/path/to/chrome-headless-shell
    zig build test-profile -Dchromium=/absolute/path/to/chrome-headless-shell -Dstrict=true

Use Chromium/Chrome for Testing 158.0.8127.107 for these pinned reports.
The runtime HTML, CSS, and JavaScript components remain pure Zig; Python,
Pillow, and Inkscape are test drivers and an SVG raster adapter only. No new
runtime dependency. Test inputs are authored locally or hash-pinned. No
sandbox-disabling flags or network navigation are used.

## Evidence

- Original 230 Chromium comparisons remain 230/230. The independent 40
  HTML tree cases remain 40/40 after seeing and fixing the original blind
  gaps. These are scoped observables, not browser or standards conformance.
- New `snapshot-dom` projection tracks decoded attribute order, namespace
  URIs and authored name/value byte offsets. Twenty authored cases match
  Chromium's tree/attribute output. Source spans are checked separately.
  The production styled and scripted paths have not switched parsers.
- The exact pinned WPT CSS case involving `all: inherit` and nested inline
  text now passes local pixel equality in each engine separately at 800×600.
  Chromium test equals Chromium reference; independently rasterized native
  Burin SVG test equals native reference. Full cross-engine pixel equality
  is *not* asserted. The official wptrunner host IPC blocker from checkpoint
  07 remains, so this is not a full official WPT result.
- The pure Zig CSS implementation now recognizes `all: inherit` for the
  supported longhand subset, with cascade priority and inline text runs,
  not every CSS-wide property or all user-agent defaults. The original
  Chromium CSS and scripted integration lanes retain their matches.
- Pinned native Test262 remains six passes and one explicitly unsupported
  callback-based case. The strict profile rejects such incomplete coverage;
  the diagnostic profile can emit results without declaring parity complete.

## Next spec groups

Keep the [spec registry](SPEC_MATRIX.md) and pinned upstream provenance
separate from test-only adapters. The new attribute/source-span projection
is a prerequisite for a shared document model; do not change all renderer
consumers until a migration preserves source identities and native tests.
Extend inline metrics and CSS layout, JS function/host semantics, and a
supported official WPT environment. Unknowns cannot pass a strict lane.

For a source-only archive replay with the exact paired report bytes and strict
negative-control check:

    python3 -B verify_v8.py /path/to/checkpoint-08.zip /path/to/zig /path/to/chromium /path/to/inkscape

The code never installs or ships a browser or rasterizer. The full profile
uses fresh installed binaries even when a previous profile output exists.
