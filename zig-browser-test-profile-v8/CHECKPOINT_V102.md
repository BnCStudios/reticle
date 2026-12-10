# Checkpoint 102: logical positioning, true clipping, and composed selector state

**1/10 whole native original site frames, target 3/10.** Bootstrap keeps the corrected native frame byte for byte. [Verified side-by-side](../zig-browser-compliance-v5/standards/site-first-frame-v98/bootstrap-side-by-side.png). Offline first frames here are scripts-off; this is not a claim of live interaction or complete pixel parity.

- [Tailwind’s Vite guide](https://tailwindcss.com/docs/installation/using-vite) advances from normalized rule 123 to 219. Passive empty-inset geometry really clips the live screen-reader label's paint without removing its DOM text. Authored logical inset sides resolve as computed values with direction and real physical/source-order precedence, including shorthands, percentages, and auto. Actual next property is stacking isolation; no Tailwind frame.
- [https://www.mozilla.org/en-US/](https://www.mozilla.org/en-US/) advances from rule 594 to 619 under the same 20 explicitly authenticated offline CSS routes. New initial positive anchor, ancestor and tightly bounded relational-state proofs preserve potentially live or negated selectors. The exact positive UI states have no active subject in this offline initial profile, independently of visit history. Real DOM/style behavior is not substituted and no Mozilla frame.
- [https://react.dev/](https://react.dev/) retains the six explicit original missing-image outcomes and the genuine two-layer select gradient blocker. No React frame.

All 2,067 historical default renderer endpoints match byte for byte, and all three ReleaseSafe unit suites pass. Pinned inventory coverage remains CSS **2,818/40,514 (6.96%)**, JS language **8,673/53,832 (16.11%)**, HTML tree **1,952/1,973 (98.94%)**.

[Verification](verification-v102.json) · [All ten outcomes](../zig-browser-compliance-v5/standards/site-first-frame-v102/visual-gate-report.json)
