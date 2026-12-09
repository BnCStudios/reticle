# Experimental absolute Color 4 paint

Stage-only patch for opaque, in-gamut sRGB rendering of Lab/LCH, OKLab/OKLCH, and color() predefined RGB / XYZ spaces. The conversion derives RGB through real transfer functions, calibrated matrices and D50/D65 chromatic adaptation where applicable; it doesn't replace CSS fixture values. Relative color, named ICC profiles, general gamut mapping, alpha compositing and CSSOM serialization remain outside the stage. A strict small near-gamut numerical tolerance captures decimal approximations to exact boundary colors, not saturated wide-gamut values. Quantization differences near a half-LSB can remain relative to Chromium's finite-precision paint pipeline. Rec.2020 uses the transfer curve observed in pinned Chromium and not the changed curve in the newer 2026-12-07 CSS draft.

- Source patch: color-absolute-v46.patch. No canonical files changed.
- Actual original WPT source and the Chromium oracle: color-reftests.py, 321 official color reftest variants in the pinned manifest, 231 safely enrolled using lexical comments vetting, 118 with target color syntax. Source/leaf references use verified exact Git blob bytes, no emitted rewrite. Whole-raster test/reference relationship and refusal/error/mismatch/unrun are separate. The standalone adapted CLI calls the same certified standards body-flow intake and Burin snapshot painter, omitting the unused network and script modes.
- Authored coverage is separate from the WPT count: color-native-controls.py uses observed actual Chromium pixels against the standalone pure Zig parser's output. Probe differences are retained and not rounded into passing assertions.

Spec: W3C CSS Color Module Level 4, https://www.w3.org/TR/css-color-4/#color-conversion-code . Full CSSOM/testharness execution, color-management and general layout are not asserted by these static tests.

## Verified results
- Combined Debug executable (SHA-256 388052487966d5102a09879431ef8c91202f8a36c8b0e6fcce04a1555aa8a39b): 15/15 stock Lab/LCH/OKLab/OKLCH URL pairs match independently in native and Chromium 158.0.8127.107. Zero baseline paired passes for these URLs and no losses. Use color-v46-combined-proof.json in the exact-binary CSS gate.
- Separate detached full target replay: 50/118 real paired stock matches, zero baseline matches, 68 native nonpasses did not use Chromium; color-v46-final-proof.json. This is not 50 verified on the final combined executable. The four green boundary originals also have a separate exact paint-identity receipt.
- ReleaseSafe cascade/style audit passed 156/156, 18/18 steps including freestanding and format. The combined program's toolchain mode is reported separately from this component audit.
