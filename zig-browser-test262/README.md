# zig-browser-test262

Runs original Test262 files on our engine (`zig-browser-js`, called `zig`
in reports) and on the pinned Chrome headless-shell, and records where each
one passes. Linux only. Test262 is not part of this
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
files, `-Dfilter=<path prefix>` narrows a slice, `-Dengine=<checkout>` takes
the engine sources from another checkout of this repository (one that has a
`zig-browser-js` directory; older commits do not), and `-Djobs` and
`-Ddeadline-ms` set the load and the wall time per result.

While working on the engine, leave out `-Dchrome`: only our engine runs, and the
scorecard refuses such a report. `-Dbaseline=<earlier report>` lists every
result that our engine no longer passes and fails if there is one.

The report is NDJSON: a header with `"format": "zig-browser-test262/2"`, then
one line per file and variant, sorted. `results_sha256` covers those lines
only; they hold no times or versions. A completed run exits 0 however many files fail.

## How results are decided

- `fail` includes every parse error, missing feature and engine limit on a
  valid file. `unsupported` means the host cannot offer what the file needs:
  a member of `$262`, a `[[CanBlock]]` value or ECMA-402.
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
- Our engine runs without a limit on instructions, so that the deadline is what
  stops a file, and with raised microtask and heap budgets; its size and depth
  limits are the defaults.
- Engine processes run on an 8 MiB stack whatever limit they inherit. An
  engine that overflows it is reported as `crash`.
- Chrome runs each file in a fresh, cross-origin isolated page, so names that
  a window defines are visible to the tests. Requests are answered from the
  checkout and never reach the network.
