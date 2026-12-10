# CSSOM shorthand state and deferred clip paths (checkpoint 91)

Native declaration mutation now expands gap (including the legacy grid
aliases), scroll spacing on physical and logical axes, flex sizing and
balanced wrap, grid placement, column rules, motion-independent animation
and transition property lists, position-try order/fallbacks, and
text-decoration longhands. The feature stores independently removable
slots, enforces per-slot priority, and serializes a compound animation or
transition only when it represents every participating list. Border-image
source can be independently restored after a border reset. In the distinct
specified-value path, clip paths with a proven CSS variable reference retain
authored tokens for later substitution; this does not compute or paint
the shape.

The shorthand verifier serves unchanged Git-pinned WPT HTML and exact
testharness and shorthand helper scripts in isolated pinned Chromium.
Each original counts once only when the stock helper finishes every named
group and Zig independently agrees on every setter, getter, round-trip,
and unrelated-longhand check. Those are actual operations on the native
declaration block, not fixture-value lookups. The clip-path original uses
the same exact specified-value replay contract. Both cohorts are disjoint
from the sealed 2,753-case prior CSS ledger.

- 30 complete Chromium-positive original shorthand variants, 18 of which
  required newer Zig behavior. The other 12 were newly enrolled, already
  working on unchanged v90.
- One exact original clip-path specified-value fixture, 44 assertions.
- 580 prior credited specified originals (5,666 native observations)
  retested without changes. 221 Zig ReleaseSafe tests passed.
- No invalid-only trials for properties unexposed by pinned Chromium,
  unsupported parser subsets, margin/padding misspelling projections, or
  partial files were added. This is CSSOM coverage, not visual parity.

Proof files contain their oracle, native, inventory, prior-ledger, and
original-source identities. The shorthand verifier can be rerun with
`--standards` pointing at the project standards helpers,
`--native` pointing to the Zig cssom_tokens_probe, and the pinned
`--chromium`, `--ledger`, and `--output` paths.
