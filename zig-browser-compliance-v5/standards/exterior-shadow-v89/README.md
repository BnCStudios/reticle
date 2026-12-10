# Bounded exterior CSS box shadows, release v89

Run verify-analytic.py with --renderer, --chromium and --output paths.
This proves 28 complete RGB comparisons against pinned Chromium 158.0.8127.107
for signed lengths, used rem font binding, CSS variables, 0 spread, a real
1280px-wide header shape, colored canvas, correct layering over and under
authored siblings, and transparent shadows. Output remains native retained
rectangular paint primitives plus standard SVG export; Chromium only samples
the reference and the browser's emitted frame. 11 negative tests require an
atomic refusal. These are authored witnesses, not original CSS reftest passes.

Covered: one square, integer, zero-spread exterior black shadow in direct
document flow/profile, supported even blur radius in 4–32px, constrained by
viewport, shadow-work and display-list bounds. No new native dependencies.
Both the normal discrete kernel and the stock analytic rectangle nine-patch
profile are implemented. This version refuses nested paint/clip, rounded or
fractional silhouettes, nonzero spread/multiple shadows, unsupported small
kernels, and external shadow resources. The fixed shadow raster work and
render-instance budget also fail closed.
Mask derives from the separable three pass raster model in Skia's documented
[SkMaskBlurFilter](https://skia.googlesource.com/skia/+/2f538e329a7d/src/core/SkMaskBlurFilter.cpp).
The analytic fast path is selected at 6 sigma + 3 on both axes, per [SkBlurMaskFilterImpl](https://skia.googlesource.com/skia/+/d2b9e48baf1697760afc1dc8ea3ad40110b8cacc/src/core/SkBlurMaskFilterImpl.cpp)
and its [integrated edge profile](https://skia.googlesource.com/skia/+/83739ee0da1e/src/core/SkBlurMask.cpp).
The stock integer mask is an implementation proof, not a claim CSS requires
this exact kernel. See [CSS Backgrounds and Borders 3](https://www.w3.org/TR/css-backgrounds-3/#box-shadow).

The unchanged Bootstrap Dashboard HTML plus both archived exact stylesheet
responses now get past the CSS shadow gate, but return UnsupportedPositionScope
without publishing any partial frame. The authored header-shaped comparison
is not a rendering of that original external site.

The exact stock sticky-header geometry oracle is included separately. It does
not claim native sticky-flex layout. The 1280×800 capture genuinely has no
scroll range, so future sticky-flex evidence must also include a deliberately
scrollable control and not treat zero displacement as proof of implementation.
