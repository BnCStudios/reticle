# v58 CSS census and v57 retention gate

The held denominator is 40,514 WPT CSS variants at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. CSS proof uses the
pinned Chromium Headless Shell 158.0.8127.107, not Node or a changed
WPT corpus.

The optional Ahem+Bold discovery lane examines only uncredited original
reftests for which at least one original endpoint explicitly loads the
pinned Ahem stylesheet. Plain endpoints use pinned Noto Sans Regular and
Bold. Ahem endpoints additionally get pinned Noto Bold as fallback for
ordinary prose; this does not replace or bold the Ahem face. Each Ahem
endpoint must independently request the exact upstream stylesheet and
font in Chromium and emit the native pinned Ahem outline marker. Unproved
dependence, unrun cases, reference disagreements, and preflight never get
score credit. Any successful discoveries are exact-current-binary
measurements, not v58 engine changes. A future candidate must replay any
newly credited relation on its own exact renderer.

From the existing WPT fixture workspace, with `V56_RELEASE` the retained
source checkout, `V57_EVIDENCE` the exact v57 proof directory, and `R`
the actual candidate renderer:

    python zig-browser-next-v58/census/static-census.py --workspace "$PWD" \
      --release "$V56_RELEASE" --output /tmp/css-leaf-catalog.json
    python zig-browser-next-v58/census/static-census.py --workspace "$PWD" \
      --release "$V56_RELEASE" --catalog /tmp/css-leaf-catalog.json \
      --prior "$V57_EVIDENCE/release-css-progress.json" --native "$R" \
      --font-plain --font-ahem-bold --strict-ahem-role --batch --jobs 2 \
      --output /tmp/ahem-bold.json.gz

The historical v57 regression gate covers 1,181 native reftest relations
under their original credited profiles, 538 specified CSSOM, 163 computed
CSSOM, 27 color-context and one independent full original physical units
testharness. It uses the sealed v57 Chromium witness, not a made-up
comparison or a new Chromium replay of every historical row. The v57
added uniform chromatic proofs require the historical alpha, color and
exact full framebuffer hash; v57 inequality proofs retain their
same-endpoint cross-engine hash guards.

    python zig-browser-next-v58/census/retain-render.py --workspace "$PWD" \
      --release "$V56_RELEASE" --v57-ledger "$V57_EVIDENCE/release-css-progress.json" \
      --v57-wide "$V57_EVIDENCE/wide-final.json.gz" --native "$R" --batch --jobs 2 \
      --output /tmp/retain-render.json.gz
    python zig-browser-next-v58/census/retain-cssom.py --release "$V56_RELEASE" \
      --v57-evidence "$V57_EVIDENCE" --v57-color-script "$V57_COLOR_SCRIPT" \
      --specified "$SPECIFIED" --computed "$COMPUTED" --color "$COLOR" \
      --source "$WPT_SOURCE" --wpt-git "$WPT_GIT" --inventory "$INVENTORY" \
      --output /tmp/retain-cssom.json.gz

Rebuild the physical probe against the candidate using
`goal-css53/build-probe.sh`, then run the existing
`goal-css53/exact-physical-harness.py` for seven exact upstream assertions.
Run `verify-retention.py --help` for the final identity and binary-bound
seal; merely adding lane counts is not sufficient.

On immutable v57b, the Ahem+Bold discovery run screened 2,249 remaining
originals, admitted 12 complete native pairs and compared five against
Chromium. Only `css/css-multicol/multicol-gap-000.xht` met the whole
proof. With the original v57 wide profile both endpoints refused font
family metrics. With this distinct profile they produced native Ahem
outlines, both requested the original Ahem assets in Chromium, and both
engines matched their own original reference at all pixels. This does not
retroactively change the v57 score. Three other visual matches had
unproved font role, and one inequality had nonidentical same-endpoint
cross-engine images.

## Candidate-only integrated replay

`v58-targeted-plan.json` is a source-attested union of **138** unique
uncredited WPT original IDs; this is a replay roster, not an additive
score or proof for a merged renderer. It includes the exact 98 guarded
first-letter punctuation pairs, 13 visible block overflow originals,
3 flow-root, 12 alpha, 10 border, one stock float-in-columns pair and the
one Ahem+Bold discovery. The first-letter group keeps its pinned Regular
face without adding Bold. Float and Ahem discovery independently prove
the exact font's role. Re-run only lanes actually present in the merged
candidate. Use `plan-targeted-v58.py` to regenerate the input plan and
`run-targeted-v58.py --help` for the candidate-bound execution.

The first combined wave runs first-letter, visible-overflow, alpha,
floats and ahem-discovery: **125** IDs. It excludes flow-root and border
while those patches are not part of that immutable candidate. No authored
geometry/pixel control enters the WPT numerator. See
`seal-css-progress.py --help` for the final score gate. It requires all
1,910 historical IDs to retain, exact final candidate renderer/probe
hashes, original source/relation evidence, and zero duplicated credit.
