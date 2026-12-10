# Checkpoint 112: Measured min-content grid rows and exact alpha foregrounds

- Implement separate min-content row sizing, with real child contributions and planned same-span increases. Definite auto tracks can stretch while min-content tracks do not. Five authored whole RGB frames match pinned Chromium; native captured-font boxes match their measured rows with glyph antialiasing separate. Unsupported relative sizing and min-content column scopes hold.
- Decode short and long alpha hex foreground colors in the actual cascade and propagate their straight channels to SVG currentColor. Six whole pinned Chromium controls match, including inheritance, variable substitution, priority, and fully transparent color.

The unchanged https://www.mozilla.org/en-US/ archive reaches rule 897 in both the pinned font and authenticated image profiles. Tailwind reaches 2703 and React remains at 547, including in the separate expected-offline asset profile. Those three paths still emit zero bytes.

All ten frozen archives replayed with scripts off: **1/10** meaningful native frames. Bootstrap's exact prior PNG remains byte-identical; 45,561 of 1,024,000 pixels differ from Chromium. All 2,067 historical snapshot endpoints are unchanged; 634 native ReleaseSafe tests pass. No standards inventory credit: CSS 2,818/40,514 (6.96%), Test262 8,673/53,832 (16.11%), HTML tree 1,952/1,973 (98.94%).

Machine-readable evidence is in `zig-browser-compliance-v5/standards/site-next-blockers-v112/`.
