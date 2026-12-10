# Twenty-three newly verified CSS reftests

Against both the exact v80 native snapshot and the frozen v81 native snapshot,
stock WPT replays establish the original relationship in 23 previously
uncredited cases: 14 CSS2 sizing, table, box, font and text pairs, three
CSS Text transform pairs and six break-spaces/newline HTML pairs. This is
new evidence for existing CSS behavior, not 23 implementation changes.

The complete discovery covered all 11,373 uncredited pairs in the bounded
13,046-pair static leaf catalog. The v80 baseline refused 11,268 pairs and
admitted 105, of which 23 qualified under the existing strict score gate.
This is a coverage result for that catalog, not a whole CSS-suite replay.
Each evidence row
contains canonical IDs, exact test/ref blobs and SHA-256s, both independent
raster relationships, and font observations.

Retained CSS accounting: 2,467 prior credits + 23 newly measured = 2,490 of
40,514 (6.15%). This is not the fraction of all CSS specifications implemented.
No WPT test/reference or font bytes are vendored here.

## Reproduction

Use the same pinned source inventories, original WPT checkout, Chromium Headless
Shell, and native snapshot CLI as in the previous checkpoints. The same
historical `standards/goal-css65/static-census.py` stock runner generates
the exact catalog and reruns the 23 IDs. No new dependencies are required.

From the existing workspace with the sealed corpus, set `D` to the candidate
checkout and `NATIVE` to the exact native renderer binary. The exact ID list is
beside this note; the original catalog is regenerated rather than copied
into the repo.

```sh
W="$PWD"
R="$D/zig-browser-compliance-v5/standards"
export PYTHONPATH="$W/zig-browser-compliance-v5" PYTHONDONTWRITEBYTECODE=1
python -B "$R/goal-css65/static-census.py" --workspace "$W" --release "$D" \
  --output "$OUT/catalog.json"
python -B "$R/goal-css65/static-census.py" --workspace "$W" --release "$D" \
  --catalog "$OUT/catalog.json" --native "$NATIVE" \
  --prior "$R/goal-css77/release-css-progress.json" \
  --ids-file "$R/goal-css81/exact-23.txt" --include-plain --font-plain \
  --font-ahem-bold --batch --jobs 4 --output "$OUT/release-23.json.gz"
```

Expected catalog SHA-256:
`5dc253a7c5ede63ef7a5ba78dd38d1382632dfba7209f76cd2b101d4068a71da`.
The final evidence requires all 23 exact IDs to be
`both_match_upstream_relationship`.
