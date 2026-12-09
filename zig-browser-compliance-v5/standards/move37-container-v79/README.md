# Checkpoint 79: authored container queries in the native renderer

An explicit first-frame mode connects the author's untouched stylesheet to
the pure Zig stylesheet collector, certified cascade, actual layout
measurements, and Burin paint. The viewport is a media-query input; the
container query reads the host's content box. The size and selected rules
are validated against final layout before a frame or receipt is emitted.

```sh
zig-styled-browser snapshot --certify-static --fixed-first-frame \
  --standards-body-flow --container-first-frame --viewport 180 100 < page.html
```

The current boundary is one original inline author stylesheet and a single
ordinary in-flow inline-size container with an independent width. Rules can
target its descendants. Active named containers, nesting, block-axis queries,
linked sheets, floats, dependent sizes, and other ambiguous configurations
are not admitted by this path. This is a static entry point, not the complete
incremental resize/session path demonstrated separately in checkpoint 78.

- [Authored proof](authored-proof.json): 14 whole-frame RGB matches against
  pinned Chromium Headless Shell 158. Includes content versus border box,
  exact thresholds, root font units, enclosing media/layer order, repeated
  selectors, and child margins (auto and fixed-height hosts, guarded and
  nested descendants). Also records 23 intended/no-frame refusals, including
  equivalent legacy diagnostics. Exact raw stylesheet and compiled carrier
  digests are separate.
- [Independent proof](independent-proof.json): six whole-frame matches,
  an explicitly refused float control, eight byte-identical legacy checks,
  disabled raw syntax checks, and three out-of-scope selector refusals.
- [Opt-out differential](optout-differential.json.gz): 2,067 unique original
  WPT source/reference HTML inputs verified by their Git blob hashes from
  the previous render ledger. In one common standards snapshot profile,
  1,852 accepted inputs and 215 refusals were byte-identical to the restored
  v77 binary. This is a regression check, not a rerun of every historical
  per-test profile, and adds zero scored WPT passes.
- [Archived site replay](archived-sites-replay.json): exact same ten
  top-level archives, original captured Chromium images as references,
  zero native site frames in this test. No live or linked-resource claim.

To rerun the offline controls, use the exact native baseline and candidate
binaries, pinned Chromium, Python Playwright, Pillow, and Inkscape. Pass
absolute paths:

```sh
python verify-authored.py --baseline /path/to/v77 --candidate /path/to/current \
  --chromium /path/to/chrome-headless-shell --out /path/to/new-results
python verify-independent.py --baseline /path/to/v77 --candidate /path/to/current \
  --chromium /path/to/chrome-headless-shell
```

No new credited passes: CSS **2,467/40,514 (6.09%)**, JavaScript Test262
**7,113/53,832 (13.21%)**, inert HTML tree **1,933/1,973 (97.97%)**.
These are scoped pinned test inventories, not full browser parity.
