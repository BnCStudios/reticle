# Standalone Test262 String/UTF-16 cohort

The structural recognizer admits complete pristine files in the pinned String,
string-literal, string-type and whitespace families. It accepts only the
existing closed primitive grammar plus direct approved String members, numeric
literal index reads, and exact top-level conditional Test262Error guards.
String index keys cannot name properties; the recognizer never evaluates test
source. All pinned files must finish before any enrolled source is sent to Zig
or the isolated Chromium realms. Browser setup separately loads exact upstream
`sta.js`; neither authored controls nor the setup contribute to the file count.

```sh
python zig-browser-compliance-v5/standards/goal-v43/string-cohort.py \
  --repo wide-test262-source \
  --prior zig-browser-compliance-v5/standards/goal-v41/test262-union.json \
  --v42 zig-browser-compliance-v5/standards/goal-v42/test262-progress.json \
  --chromium /path/to/pinned/chrome-headless-shell \
  --harness /path/to/zig-test262-subset --output string-cohort.json
```

The output keeps the exact Git blob and SHA-256, attempted modes, assertion
counts, actual diagnostics and disposition for each enrolled path. A file is
verified only if every metadata-required mode matches both engines. It is
disjoint from the frozen v42 868, but other v43 cohort reports may overlap:
union paths before counting. Lone-surrogate output isn't implemented by this
lane; its unpassing cases aren't counted.
