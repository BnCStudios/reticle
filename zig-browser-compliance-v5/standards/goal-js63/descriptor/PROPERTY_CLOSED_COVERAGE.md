# Exact literal data-descriptor helper coverage

This adapter increases measured coverage only. It does not implement or change JavaScript VM semantics. Test262 is pinned to `169bb1606b2fa39589677883e833eb5ebf210cd9`; cohort excludes all 6,456 v62 credited paths, harness self-tests, and the new Set/Map scope. Diagnostic scan: 3,530 positive classic scripts declaring only `propertyHelper.js` and calling `verifyProperty`, with 116 native v62 whole-file candidates. Static scoped admission retained 89 of them; no credit for diagnostic discovery or admitted syntax.

Only the existing `verifyProperty(obj, literalKey, literalDataDescriptor, optionalLiteralRestore)` subset is allowed, including explicit undefined as the missing-property descriptor. Authored controls refuse missing metadata include, accessor descriptor expectations and harness mutation. The options grammar allows only literal boolean restore. The whole-file AST policy remains closed to unbound names, unknown shapes and unsupported control modes. The Node-bundled pinned Acorn is a test-only syntax analyzer; JS reference execution is in pinned Chromium, not Node. Test source is original and the harness runs each required original strict/sloppy mode.

Chromium runs exact default `sta.js`, `assert.js` and the original declared `propertyHelper.js` together in its fresh script realm. Zig uses the preexisting, proven descriptor seam with `--property-helper` to test data descriptors and operations on genuine native objects. The gate requires each actual original assertion sequence to finish with equal observed cardinality, no error, and no failed assertion. Predecessor native observations for all 178 winning modes agree with the candidate; counted as already-supported coverage, not new implementation.

Exact candidate SHA `bac863e655d6fd22a5cdb1e88b4509a2bcab105c04b175ce5b136ab8339893a1`; headless Chromium 158.0.8127.107 SHA `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`. Results: **89 original files, 178/178 required mode pairs**. No overlap with other new JavaScript lanes. Evidence `collection-property-replay.json.gz` SHA `dc0febf133ed907818a25b50c89cfb9801f0fbbbba2a8eefae284568130b30be`.

Re-run at repository root:
```sh
s=zig-browser-compliance-v5/standards
python <lane>/replay.py --standards "$s" --repo <pinned-Test262-checkout> \
  --ledger "$s/goal-js62/release-js-progress.json" --roster <lane>/discovery.json.gz \
  --chromium <pinned-shell> --native <exact-candidate-harness> --output /tmp/property-closed-proof.json.gz
```
