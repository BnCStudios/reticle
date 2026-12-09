# Attribute absence, stock contrast and the next site blockers

The same ten top-level-only archives remain **0/10**. Separate linked replays
use the unchanged archived HTML and individually pinned CSS. None of the
URLs below gained a Zig frame.

- https://getbootstrap.com/docs/5.3/examples/dashboard/ advances past the
  calendar-picker selector. The fresh, immutable snapshot proves that no
  element has the required bare `list` attribute. A live text input with a
  datalist still refuses in Zig; pinned Chromium independently shows the
  style actually reaches that live picker in the user-agent shadow tree.
  The next real stop is `-webkit-appearance:button` (rule 58, byte 8587,
  original CSS byte 8936).
- https://tailwindcss.com/docs/installation/using-vite clears its
  `prefers-contrast:more` branch under the explicit stock no-preference
  profile. The next exact rule is `@container not (min-width:28rem)`
  (first captured stylesheet, raw byte 463004). Active contrast is not
  implemented.
- https://vercel.com/ likewise still reaches an actual container query. Its
  measurement belongs to a qualifying ancestor, not the viewport.
- https://threejs.org/examples/webgl_geometry_cube.html retains the exact
  enriched [scripts-disabled black image](../checkpoint-66/README.md),
  not a working WebGL scene.

Four paired authored pixel comparisons match Chromium. Nine unproved or live
controls refuse. No authored or site control is original WPT credit.

[Ten archived URL outcomes](all-ten-top-level.json) ·
[Linked captures](budget-and-sites.json) · [Enriched checks](enriched-standards.json) ·
[Attribute proof and matching real picker control](immutable-attribute-proof.json) ·
[Stock contrast controls](tailwind-condition.json) ·
[Exact container rule trace](tailwind-next-container.json).
