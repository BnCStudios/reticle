# Lossless internal UTF-16 / String operations

Canonical WTF-8 is internal only. JavaScript syntax and ordinary host input
and output still require valid UTF-8. Source escape decoding, character
indexing, slicing, search, ordering, joining, and equality retain all UTF-16
code units. Adjacent halves canonicalize to one valid scalar when rejoined.
Ordinary callbacks reject isolated surrogates before invocation; the
isolated Test262 assertion host may inspect the true JS value. The CLI
reports an explicit error with zero stdout for a final isolated surrogate.

This cohort uses exact original Test262 Git blobs and both required modes
against pinned Chromium. The runner excludes the frozen v43 verified set,
admits a complete closed standalone script only, and never replaces an
assertion, rewrites a failure branch, or evaluates an unreviewed script.

```sh
S=zig-browser-compliance-v5/standards
python "$S/goal-v44/string-lossless.py" --repo wide-test262-source \
  --v41 "$S/goal-v41/test262-union.json" \
  --v42 "$S/goal-v42/test262-progress.json" \
  --v43 "$S/goal-v43/test262-progress.json" \
  --chromium /path/to/pinned/chrome-headless-shell \
  --harness /path/to/zig-test262-subset --output string-lossless.json
```

Scope is bounded. Primitive static string constructors and padded strings
respect the VM's storage and argument budgets; object coercion remains
unsupported. A positive fixture with more constructor arguments than
allowed is recorded as a native gap, not counted as passing.
