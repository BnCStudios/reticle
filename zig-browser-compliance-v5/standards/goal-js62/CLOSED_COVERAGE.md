# Closed Test262 adapter coverage, no JavaScript VM changes

Pin: Test262 `169bb1606b2fa39589677883e833eb5ebf210cd9`, 53,832 tracked standalone files. This lane does not claim the unrun remainder passes. It excludes every previously credited ID and every harness self-test.

Discovery was a separately bounded native-only preflight on 5,380 uncredited, unchanged Test262 originals from selected implemented built-in and core language families. 1,128 closed-runtime candidates had no helper includes, positive classic-script metadata, observed assertions, and native success in every required execution mode. Preflight and source-token admission do not count as passes. The release evidence includes the fixed 1,128-candidate roster (with Git object IDs) so a new runner can replay the same cohort without rerunning discovery.

The adapter statically parses exact classic source and rejects unknown AST shapes, free global names, host or dynamic-code names, embedded strict directives, harness shadowing or mutation, and unsupported patterns. Its test-only Acorn 8.18.0 parser is tied to the bundled parser SHA in Node v24.22.3; Node is never the JS oracle or browser runtime, and no runtime dependencies are added. The verifier allows a limited set of statement, declaration, and expression shapes; it does not claim to be a general safe evaluator for arbitrary inputs. Chromium runs exact stock bytes in fresh script realms under the existing no-network harness, with only the unchanged Test262 default `sta.js` and `assert.js` and the existing non-semantic observation seam. Zig runs exact bytes in its own native assertion harness. The canonical strict prefix is applied as needed in both; non-strict keeps the exact original file unchanged. Each scored file requires all its modes, all observed checks matching and no phase, errors, or mismatches. Counts reflect complete original files, not subtests or authored controls.

The final candidate evidence uses native harness SHA `949f16e8289cbc9482a4f3cf300f71b3c1f9f1e3e97bee1c61d81018f78aeeae` and Chromium Headless Shell 158.0.8127.107 SHA `b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614`. This lane is directly distinct from newly implemented VM behavior: the same 973 originals already passed on the v61 VM, and their newly recorded coverage is not claimed as 973 engine fixes.

Re-run from the repository checkout with the publication's test fixtures and programs:
```sh
python <lane>/prepare-prior.py --standards zig-browser-compliance-v5/standards --output /tmp/v61-credited-js.json
python <lane>/replay.py --standards zig-browser-compliance-v5/standards \
  --repo <pinned-Test262-checkout> --roster <lane>/native-uncredited-preflight.json.gz \
  --prior /tmp/v61-credited-js.json --chromium <pinned-shell> --native <Zig-phase-harness> \
  --output /tmp/closed-test262-proof.json.gz
```
