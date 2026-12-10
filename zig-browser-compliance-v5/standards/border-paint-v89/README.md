# Straight CSS border strokes

The browser cascade keeps the used width of painted styles while `none` and
`hidden` remain widthless. The styled-frame edge paint uses disjoint bands
for equal four-side or isolated single-side square `double` borders; less
than 3px collapses to solid. Neutral currentColor `groove`/`ridge` draws
opposed bevel bands; `inset`/`outset` use one bevel per edge.
Explicit colored bevels, rounded bevels, mixed bevel/solid joins and
multi-side unequal doubles are refused rather than drawn as solid. The
column-rule painting envelope is unchanged by accepting more border styles
in the common value parser. Paint geometry remains the existing straight,
integral frame path.

WPT evidence is two unchanged complete original `!=` reftest variants.
Both engines must satisfy the declared relation against the exact reference
for each original. This is not a direct pixel-equality claim across engines
for antialiased miter joins. No newly verified CSSOM variants.
The exact original cohort and engine hashes are in `focused.json`. The
`replay.py` side-by-side verifier, `target.txt` original URL roster, and
`authored.py` control harness are provided for reproduction.

The broader scan admitted 317 originals. The other 315 native results,
including diagnostics and RGB commitments when emitted, were unchanged.
All 72 designed controls matched Chromium across both box centerlines.
All 50 double controls also matched the entire RGB image; 22 bevel controls
have known antialiasing differences at diagonal joins. The style component
passed 209 ReleaseSafe Zig tests. Authored cases are not WPT credit.
