# Inert HTML parser scripting flag

The new command switches the **tree builder's scripting flag**, not page
execution. It returns the same document observation model used by the
existing inert DOCTYPE observer. No resource is loaded; a `script` element's
source remains data. The established `snapshot`, `snapshot-strict`,
`snapshot-dom` and fragment commands still use the unchanged parser mode.

```sh
printf '<!doctype html><noscript><strong>A</strong></noscript>' |
  zig-html-tree snapshot-parse-scripting-enabled
```

Eight exact pinned originals change classification from unscored to
verified in this mode. Published accounting (same 1,973 original HTML
tree-construction entries): **1,941/1,973 (98.38%)**, of which 1,933
are established default parser mode and eight use the opt-in flag. Of
the 32 uncredited records, 17 are Chromium/upstream reference disagreements,
six need script execution, and nine are outside the current envelope.
This is not runtime/DOM API or general HTML compliance.

Reproduce on an isolated checkout of each revision with Zig 0.17.1.
Use absolute paths to the exact revision checkout, Zig compiler and output
locations. Build the oracle binaries and independently generate the evidence:

```sh
"$ZIG" build-exe -fno-llvm -fno-lld -O ReleaseSafe --dep dom \
  -Mroot="$CHECKOUT/zig-browser-html-oracle-v6/src/main.zig" \
  -Mdom="$CHECKOUT/zig-headless/src/dom.zig" -femit-bin="$ORACLE"
python classify.py "$WPT_RESOURCES" "$WPT_GIT" "$PRIOR_LEDGER" > classification.json
python reference.py --cases classification.json --wpt "$WPT_RESOURCES" \
  --chromium "$CHROMIUM" > reference.json
python check.py --baseline "$OLD_ORACLE" --candidate "$NEW_ORACLE" \
  --reference reference.json --wpt "$WPT_RESOURCES" --git "$WPT_GIT" > native-proof.json
python seal.py --prior "$PRIOR_LEDGER" --native native-proof.json --output release-html-v81.json
```

`WPT_RESOURCES` is `html/syntax/parsing/resources` from the exact pinned WPT
tree, `WPT_GIT` is its repository, and `PRIOR_LEDGER` is
`../goal-html77/release-html-v77.json`. The runner verifies all 62 upstream
data blobs, replays 1,973 documents across 6,331 default invocations, and
verifies the eight targeted original trees against Chromium and WPT.
Chromium runs offline with CSP forbidding scripts, frames and resources.
The native runner independently checks three resource attributes elicit no
request to a controlled loopback listener, actual inline script remains
literal text, and malformed operation arguments and invalid UTF-8 refuse.
