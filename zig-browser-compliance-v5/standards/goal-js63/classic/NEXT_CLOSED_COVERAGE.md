# Expanded JavaScript whole-file evidence

This test-only extension compares unchanged positive classic scripts at pinned Test262 `169bb1606b2fa39589677883e833eb5ebf210cd9` in the existing native Zig VM and Chromium Headless Shell 158.0.8127.107. It implements no JavaScript runtime behavior. The v62 predecessor is 6,456 out of 53,832 standalone paths. Set and new Map implementation lanes are separate, with no overlap.

The scanner selected 20,819 still-uncredited eligible-metadata originals across built-ins, language, Annex B and imported staging directories. The diagnostic native preflight identified 891 files with observed checks in every required mode, including 42 that declared the pinned upstream `compareArray.js`. Preflight proves no coverage. The parser applied the prior fixed Acorn version and source SHA, local lexical scopes and closed AST shape restrictions; exact observer calls cannot be shadowed or mutated. The only new admission channel is a file that declares exactly `compareArray.js` and calls the actual `assert.compareArray` API. A no-include file cannot use that API. Chromium loads only the actual default `sta.js` and `assert.js` files plus the original `compareArray.js` when declared; existing Zig compareArray seam tests real runtime values. Both lanes execute all source bytes with the canonical mode prefix where required. Explicit original `"use strict"` directives are refused rather than displaced by instrumentation.

On the exact v62 baseline harness, 465 originals were AST-admitted and all 855 required modes were replayed; 450 passed both engines in every required mode (825 passing mode pairs). This includes 38 complete files declaring exact `compareArray.js`. Fifteen separate ToPropertyKey-once fixture files entered the Chromium script and failed the actual upstream assertion, so they receive zero coverage despite their Zig native successes. No authored or harness self-tests contribute.

Re-run from repository root:
```sh
s=zig-browser-compliance-v5/standards
python <lane>/replay.py --standards "$s" --repo <pinned-Test262-checkout> \
  --ledger "$s/goal-js62/release-js-progress.json" --roster <lane>/discovery.json.gz \
  --chromium <pinned-shell> --native <exact-candidate-harness> --output /tmp/next-closed-proof.json.gz
```

The exact v63 Set/Map release candidate (native SHA `bac863e655d6fd22a5cdb1e88b4509a2bcab105c04b175ce5b136ab8339893a1`) repeated the same 450 whole-file positives and 15 excluded reference disagreements. `collection-exact-replay.json.gz` SHA `d8891f8bc0ac09735a7208acf36da46fc614ef7e770ca94c162d26a56297ca75`. No case overlaps the separately implemented Set/Map passes or the property descriptor adapter lane.
