# zig-browser-test262-v1

Runs original Test262 files on the v4 engine (`zig-browser-js-core-v4`), the
v2 engine (`zig-browser-js-v2`) and the pinned Chrome headless-shell, and
records where each one passes. Linux only. Test262 is not part of this
repository: supply a clean checkout of the commit named in `src/checkout.zig`.
The runner refuses any other commit, a checkout whose `test` or `harness` files
are missing (as in a sparse checkout) or changed, and any other Chrome.

```sh
zig build test262 -Doptimize=ReleaseSafe \
  -Dtest262=/abs/test262 -Dchrome=/abs/chrome-headless-shell -Dout=/abs/report.ndjson
zig build test
zig build fmt-check
```

`-Dslice=all` runs `test/language` and `test/built-ins` instead of the BigInt
files, `-Dfilter=<path prefix>` narrows a slice, `-Dengines=<checkout>` takes
the engine sources from another checkout of this repository, and `-Djobs` and
`-Ddeadline-ms` set the load and the wall time per result.

The report is NDJSON: a header, then one line per file and variant, sorted.
`results_sha256` covers those lines only; they hold no times or versions.
A completed run exits 0 however many files fail.

## How results are decided

- `fail` includes every parse error, missing feature and engine limit on a
  valid file. `unsupported` means the host cannot offer what the file needs:
  a member of `$262`, module code, a `[[CanBlock]]` value or ECMA-402. It is
  also used when v4 hides the type that a runtime-negative file must check.
- A file that expects a SyntaxError passes only where the target can parse the
  syntax that the file uses. Before a run, every target gets small valid
  programs for each syntax family in `src/syntax.zig`. If it rejects one, gives
  up on it or crashes, its SyntaxErrors on files that use the family are
  `unsupported`. The header lists these families as `syntax_missing`.
- Which families a file uses comes from its `features` and from its tokens, as
  the file itself cannot be parsed. The method has limits: an engine that
  parses a family's probes but not a rarer form of it still passes a file for
  the wrong reason, probes run in sloppy mode only, and code inside strings
  (`eval`, `Function`, `RegExp`) is not looked at.
- v4 functions do not outlive the script that defines them, so v4 receives
  the harness and the test joined as one script. Both count towards its fixed
  source limit.
- v4 is given a callback host only for async files, which need `print`; with
  one attached it refuses regular expression literals.
- v2 runs with raised instruction, microtask and heap budgets; its size and
  depth limits are the defaults.
- Engine processes run on an 8 MiB stack whatever limit they inherit. An
  engine that overflows it is reported as `crash`.
- Chrome runs each file in a fresh, cross-origin isolated page, so names that
  a window defines are visible to the tests. Requests are answered from the
  checkout and never reach the network.
