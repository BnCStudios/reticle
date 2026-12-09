# Checkpoint 79: authored container queries reach Burin paint

[Reproducible proof, native command, and supported scope](zig-browser-compliance-v5/standards/move37-container-v79/README.md).

The opt-in first-frame renderer now reads an actual authored stylesheet,
measures the eligible container's content box, and paints the guarded rules.
Fourteen authored frames match Chromium pixel for pixel. Default-path
output is unchanged across 2,067 pinned WPT inputs in the differential.
This first-frame path does not yet render any of the ten archived site inputs
or add scored WPT credit.

CSS **2,467/40,514 (6.09%)**, JavaScript **7,113/53,832 (13.21%)**,
inert HTML tree **1,933/1,973 (97.97%)**.
