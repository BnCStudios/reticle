# First-frame focus and deferred grid feature queries

The same ten top-level-only archives are still **0/10**. Separate linked
replays use the original archived HTML and independently pinned CSS; none
of the following URLs gains a new site frame.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ advances past
  `button:focus:not(:focus-visible)` in the certified fresh, script-disabled
  frame. Its next blocker is the `::-webkit-calendar-picker-indicator`
  selector at normalized rule 57, byte 8426 (original CSS byte 8775).
- https://tailwindcss.com/docs/installation/using-vite now evaluates
  `@supports (grid:var(--tw))` in the pinned stock comparison profile. This
  does not enable the grid shorthand for paint. A matched unsupported
  declaration still refuses. The next exact gate is
  `@media (prefers-contrast:more)` at raw CSS byte 432944.
- https://vercel.com/ still reaches an unsupported container query on the
  expanded, pinned capture path. https://threejs.org/examples/webgl_geometry_cube.html
  retains the exact enriched [scripts-disabled black comparison frame](../checkpoint-66/README.md),
  not a working WebGL scene.

Five actual 180×100 authored first-frame pixel comparisons match Chromium.
Seven live or unproved controls still refuse. Separate Chromium controls
demonstrate the difference between click focus, keyboard-visible focus,
and scripts-enabled programmatic focus. The static proof does not change
how interactive focus behaves and is not original WPT credit.

[Ten exact URLs](all-ten-top-level.json) · [Linked capture results](budget-and-sites.json) ·
[Enriched comparisons](enriched-standards.json) ·
[Focus proof and real interaction witnesses](initial-focus-proof.json) ·
[Deferred grid controls](tailwind-condition.json) ·
[Exact next contrast trace](tailwind-next-media.json).
