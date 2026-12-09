# Checkpoint 61: CSS selectors, containing-block sizes and typed transforms

**2,375 / 40,514 (5.86%)** original pinned CSS WPT variants,
up **93**. All **2,282** previously verified variants were retained.

- CSS selector tokenization reads non-ASCII identifiers, treats comments as
  token boundaries, supports the tested no-namespace attribute form, and drops
  a whole rule only for a proven invalid selector list. Valid but unsupported
  branches still refuse rather than changing the cascade.
- Known zero CSS lengths stay typed, including context-dependent length units
  that need no measurement at zero. Percentages remain percentages.
  Ordinary box padding resolves all four axes against its containing inline
  width, including nested and mixed shorthand cases, without rounding fractional
  geometry. Percentages in unimplemented layout modes still refuse.
- Nonempty normal block clearance shares the adjoining child margin strut with
  the float calculation where applicable. Positive and negative margin
  cases use the real float floor and preserve independent border geometry.
- The measured SDR output route clips opaque Lab-family channels only at device
  output; it does not change CSSOM, wide-alpha policy or HDR.
- Typed CSSOM now serializes ordered 2D/3D transforms, perspective and origins
  where actual reference dimensions are available. Seven original harnesses
  passed 97 assertions. Transform paint and hit testing are unchanged.

**86** new original reftests matched both engines and stock relationships.
For **86**, the identical original and font profile failed admission
on v60; the other 0 had admitted endpoints on v60 and are
not claimed as proven new engine fixes. Counts are in the
[sealed ledger](../zig-browser-compliance-v5/standards/goal-css61/release-css-progress.json)
and [coverage summary](../zig-browser-compliance-v5/standards/goal-css61/coverage-summary.json).
Authored controls and reference disagreements do not count.

Reference Chromium Headless Shell `158.0.8127.107`; WPT pin
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. No new runtime dependencies.
Separate, unchanged: HTML tree **1,326/1,973 (67.21%)** and Test262
**5,384/53,832 (10.00%)**. These are not general browser or Web API parity.
