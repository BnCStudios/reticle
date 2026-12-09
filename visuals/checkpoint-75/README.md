# Pinned author-selector grammar and URL replays

The same ten top-level-only archives are still **0/10**. The linked
replays use unchanged archived HTML with separately pinned CSS.

https://getbootstrap.com/docs/5.3/examples/dashboard/ now clears the
`::-moz-focus-inner` rule and reaches `textarea{resize:vertical}`
(normalized rule 61, byte 8831; raw stylesheet byte 9180). It still has
no frame. All three held responses succeeded. The authored parser
rule is not a vendor-specific site bypass: pinned Chromium verifies
that the unsupported pseudo invalidates an ordinary selector list,
including an otherwise valid sibling. The valid branch in
`:is()` or `:where()` survives. The unproved portable profile still
refuses this selector.

https://tailwindcss.com/docs/installation/using-vite and https://vercel.com/
still reach actual container queries. https://threejs.org/examples/webgl_geometry_cube.html
retains the previously enriched [scripts-disabled black frame](../checkpoint-66/README.md),
not WebGL.

[Ten archived URLs](all-ten-top-level.json) · [Linked comparisons](enriched-standards.json) ·
[Pinned Chromium CSSOM proof](chromium-selector-profile.json) ·
[Zig result plus exact old/new site receipts](moz-proof.json).
