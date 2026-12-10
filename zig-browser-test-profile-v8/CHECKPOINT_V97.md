# Checkpoint 97: the first whole original site frame

**One of the original ten pages now renders in Zig. Target: 3/10.** The same unchanged [Bootstrap Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) original HTML and both original linked stylesheets produce a complete native 1280×800 frame. This is an offline, frozen, scripts-off replay in both engines, not a claim about live JavaScript, pixel parity, or interaction.

[Compare Chromium (left) and Zig (right)](../zig-browser-compliance-v5/standards/site-first-frame-v97/bootstrap-side-by-side.png) · [Zig PNG](../zig-browser-compliance-v5/standards/site-first-frame-v97/bootstrap-zig.png) · [Chromium PNG](../zig-browser-compliance-v5/standards/site-first-frame-v97/bootstrap-chromium.png)

Native output includes the header, labeled navigation and its SVG icons, Share/Export and calendar controls, both headings, all 85 original table cells, and the fixed rounded theme control. The independently measured table checks match all 595 original cell geometry, baseline and text-width observations at 1/64px. Native table text is real Noto outlines, no fixture substitutions. The fixed control now uses the real uniform, opaque rounded shell and shared hit-testing geometry.

62,884 of 1,024,000 pixels (6.14%) differ. In particular, Zig currently draws table separators in black rather than Chromium’s light gray. Glyph antialiasing and small placement differences also remain. This report intentionally does not call the render pixel-identical.

The ten-site regression gate stayed on the same corpus. Mozilla and Tailwind work continues separately. React font matching and genuine bounded CSS nesting are available as controlled backup paths; no React frame is counted.

All 2,067 previous default-render outputs remain byte-identical. No new full-inventory scoring: CSS **2,818/40,514 (6.96%)**, JavaScript **8,673/53,832 (16.11%)**, HTML tree **1,952/1,973 (98.94%)**.

[Integrated verification](verification-v97.json) · [All ten exact outcomes](../zig-browser-compliance-v5/standards/site-first-frame-v97/visual-gate-report.json)
