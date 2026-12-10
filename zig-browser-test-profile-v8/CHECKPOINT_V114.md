# Checkpoint 114: Real tabular glyphs and premultiplied vertical gradients

- Select actual Inter tabular glyphs through the bounded GSUB SingleSubst path and use their advances for native layout. CSS numeric-variant and explicit feature-setting precedence remain separate. All 72 pinned authored advances match Chromium exactly; 12 context-dependent shaping cases hold. The exact archived version button uses the measured Inter variant, not a blanket monospace substitution.
- Paint vertical linear gradients with real stop fixup and premultiplied sRGB alpha. The authored hard stop matches exactly; four authored interpolated frames, including the exact React black-to-transparent palette, differ by at most one channel unit. Three unsupported cases refuse atomically.

The unchanged Tailwind capture advances to rule 3167. React reaches 567, including the separate tested expected-offline asset profile. https://www.mozilla.org/en-US/ stays at 912. Those three still emit zero native frame bytes.

Same ten archived pages with scripts off: **1/10** meaningful native first frames. Bootstrap's prior PNG is byte-identical (45,561 of 1,024,000 pixels differ from Chromium). All 2,067 historical outcomes remain byte-identical and 637 native ReleaseSafe tests pass. The frozen inventory is unchanged: CSS 2,818/40,514 (6.96%), Test262 8,673/53,832 (16.11%), HTML tree 1,952/1,973 (98.94%).

Machine-readable evidence is in `zig-browser-compliance-v5/standards/site-next-blockers-v114/`.
