# Typed color functions and late-bound currentColor

The same Zig algebra supplies CSSOM and certified native paint. Extended-range,
optional channels and alpha survive conversion and interpolation. It does not
interpolate already clipped 8-bit RGB.

- Mix in the declared sRGB, wide RGB, XYZ, Lab, OKLab, HSL, or HWB coordinates.
  Carry analogous missing channels, premultiply ordinary components by alpha,
  interpolate the angle separately, and distinguish zero interpolated alpha
  from the opacity multiplier for authored weights that sum to below one.
- Resolve relative channels from the typed origin. Compute bounded number and
  calc channels in their respective units; replace alpha independently; choose
  black or white by comparing deterministic WCAG contrast ratios.
- Keep directly authored background color expressions symbolic through explicit
  inheritance and rebind currentColor to the receiving node's text color. Text
  color expressions read inherited text color instead. Preserve the original
  font and palette inputs on inherited expressions; refuse temporary
  variable expansions which could need rebinding.
- Refuse unresolved context, physical wide gamut, translucent paint, gradients,
  and the variadic mix syntax Chromium has not enabled. Broader symbolic calc
  serialization and stylesheet context remain scoped limitations.

## Evidence

The isolated v57 candidate added 23 unique original CSS WPT variants versus
the sealed v56 ledger. Both engines reproduced 17 exact stock test/reference
relationships; another 13 leaf pairs did not admit natively. The closed value
adapter accounts 38 original variants and 30 paired passes, including all 24
previously paired color variants. Six were new: contrast valid, invalid and
computed, relative invalid and explicit opaque alpha, and alpha invalid. Two
whole native matches disagree with Chromium/stock expectations; no credit
claimed. Thirteen independent computed control values directly agreed with
Chromium, and six whole authored framebuffers agreed byte-for-byte. Authored
and unit controls never add WPT credit.

Run the following from the pinned fixture workspace. The value runner needs
checkout-local test-only links to the pinned wpt-css-corpus-v12,
chromium-reference-local, and wide-conformance-v16 directories. Do not package
symlinks, toolchain, or corpora.

    D="$RELEASE/zig-browser-compliance-v5/standards/goal-css57"
    P="$RELEASE/zig-browser-compliance-v5/standards/goal-css56/release-css-progress.json"
    python "$D/render-replay.py" --workspace "$PWD" --native "$RENDERER" \
      --prior "$P" --output color-render.json.gz --include-plain --batch --jobs 3
    python "$D/color-replay.py" --native "$COLOR_PROBE" --chromium "$CHROME" --output color-cssom.json
    python "$D/color-controls.py" --native "$RENDERER" --probe "$COLOR_PROBE" \
      --chromium "$CHROME" --output color-controls.json

Build COLOR_PROBE from zig-browser-style/src/color_cssom_cli.zig using the pinned
Zig 0.17.1 compiler. Playwright, Chromium and Inkscape are test tools only.

Primary specs: https://drafts.csswg.org/css-color-4/#interpolation and
https://drafts.csswg.org/css-color-5/#color-mix.
