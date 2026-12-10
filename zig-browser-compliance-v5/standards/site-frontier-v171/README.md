# Checkpoint 171: Grid alignment, archive PNG decoding, and sticky geometry

- The unchanged homepage at https://www.mozilla.org/en-US/ clears aligned
  Grid text and the transparent weighted suffix without losing the
  suffix's actual occupied width. Native decoding of the original 62×64
  indexed PNG produces the expected 15,872 RGBA bytes. The paired archive
  now fetches 19 authenticated SVGs, 1 PNG, and a known 404. PNG decode and
  transport are separate from painting; the original stops at a distinct
  mixed-font run, with no complete frame.
- Vercel's opt-in archive route keeps blend typed. An explicit
  missing-source proof covers a childless CSS-background case, not a
  visible HTML image, descendants or live paint. Bounded two-axis
  intrinsic sizing keeps the real measured or fallback dimensions.
  Independent authored controls had seven exact full RGB results; the exact
  original now reaches a three-layer background and emits no frame.
- Native sticky positioning evaluates the absolute child's real displaced
  padding box without hiding the original effect semantics. In the integrated
  compiled CLI, all four authored RGB controls match Chromium and the four
  unsupported conditions refuse. React still requires its real static flex
  navigation containing block and ordered backdrop paint.

Replayed all ten frozen archives: **1/10** offline scripts-off native first
frames. Both Bootstrap PNGs and all 2,067 retained outcomes held. Native test
batches: 338 cascade, 351 intake, 114 layout, plus PNG decoder checks.
CSS 7.23%, JS 17.18%, HTML tree construction 99.14%, all unchanged.
Author controls and unsupported-stage breakthroughs do not count as site
frames. The referenced native path never borrows a reference-engine bitmap.
