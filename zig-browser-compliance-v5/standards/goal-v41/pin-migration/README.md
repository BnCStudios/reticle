# Exact vendored-to-standalone Test262 migration

The seven previously reviewed family manifests and old paired reports are
SHA-pinned by the runner. Each enrolled fixture must match (1) a reviewed
local file and its SHA-256; (2) the same path and bytes in the frozen WPT vendored
tree; (3) the identical path, Git blob and bytes in standalone Test262
`169bb1606b2fa39589677883e833eb5ebf210cd9`. Files already enrolled in the frozen
399 or functions 34 are excluded. Browser and native run both default strict
and non-strict variants, check assertion counts, and distinguish parse and
runtime errors. Native narrow diagnostics are checked against the original
sealed per-fixture expectation, including DuplicateBinding early errors.

Run from the component root with the corresponding local source trees:

```sh
python wide-conformance-v41/pin-migration/replay.py \
  --repo wide-test262-source \
  --vendored wpt-css-corpus-v12/wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32/third_party/test262 \
  --rosters zig-browser-js-core-v4/test \
  --standards zig-browser-compliance-v5/standards \
  --baseline wide-conformance-v40/default-js.json \
  --chromium /path/to/pinned/chrome-headless-shell \
  --harness /path/to/zig-test262-subset --output result.json
```

This is an exact lower bound over file IDs, not a claim that other Test262
files or arbitrary JavaScript are runnable. No new unreviewed JS executes.
