# Checkpoint 152: shared layout, author cascade, and the four-site gate

- The unchanged homepage at https://www.mozilla.org/en-US/ now goes through
  real measured nested flex rows, content-sized percentage titles, static
  flex-item stacking, legacy inert leaf flex sizing, and a relative grid
  with no inset shift. Owners retain source identity and their paint order.
  The next native refusal is a visibility scope in the hero, not a frame.
- The unchanged Bootstrap Dashboard's linked offset path now preserves
  Chromium's DPR-one generated border widths and its separate subpixel
  inline margins. All four linked offsets progress to author appearance,
  with no output from that alternate entry yet. The existing Dashboard
  first-frame PNG is byte-identical.
- React's unchanged styles advance through live direction-qualified rules
  (1126 to 1160). Real LTR background sizing stays in the cascade. The HTML
  case-folding path does not assume SVG, MathML or XHTML values are folded.
  The exact replay next refuses escaped declaration tokens.
- The independent verification gate binds the original ten via a pinned
  manifest, all CSS response hashes, renderer, offline Chromium reference,
  frame hashes and freshly measured RGB. It rejects flat or stale PNGs,
  changed inputs, atomicity violations and false totals.

Integrated evidence: 777 native unit cases and zero changes in 2,067 retained
replays. **1/10** scripts-off offline native first frames. This is not
Chromium visual or interaction parity. Pinned standards counts are unchanged:
CSS 2,930/40,514 (7.23%), JS 9,250/53,832 (17.18%), HTML tree 1,956/1,973
(99.14%). No scores are awarded for advancing within archive processing.

The paired authored controls exercise overlap/order, flexible spacers,
relative grid and direction-qualified selectors. Some controls were run on
independent candidate builds, with their binary pins preserved. The exact
archive and retention receipts were regenerated from the integrated binary.

Replay with `site-replay-v92/replay.py`, then run
`gate.py --manifest ../site-gate-v81/asset-manifest.json --receipt ten.json
--frames FRAME_DIR --renderer RENDERER --out audit.json`. The included
`test_gate.py` exercises the 1/10 checkpoint receipt and its two matching
PNG files from that replay, with 12 deliberate corruptions rejected.
