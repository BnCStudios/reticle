# Scoreboard

`zig-browser-scoreboard` builds one scoreboard from result files. It runs no browser and no tests itself.

```sh
zig build run -- --commit "$(git rev-parse HEAD)" \
  --paired /path/to/paired-report.json \
  --test262 /path/to/test262-report.ndjson \
  --benchmark /path/to/benchmark.json \
  --wpt ../zig-browser-wpt/src/baseline_scorecard.json \
  --json /path/to/scoreboard.json
```

- `--commit` is required, must be a full hash and is printed as given. Only Test262 reports name the commit of the engine source, and the table says when it is another one, also when the source was modified as well. The other files name none, so the program cannot check that they belong to it.
- `--paired` takes a `zig-browser-paired/2` report and may be repeated. Runs that agree confirm each other's rows and are counted once. One table holds one build: another executable of our engine is refused, and so is a report about any other engine. Runs that disagree on a slice they share are refused, also when only Chrome's evidence differs, with or without input. The order of the files does not matter. `human_agent` becomes a table of its own; if it says it failed, it is checked in the same way and then named without its rows.
- `--test262` takes a `zig-browser-test262/2` report and may be repeated. Our engine (`zig`) and Chrome are counted separately, and a file counts as passed only when every variant passed. The table names the slice, and a filtered run is marked as part of it with its filter; an unfiltered slice must have as many files and results as it has at the pinned commit, so changing the runner's selection means updating `sliceSize` in `src/test262.zig`. The board holds counts and `results_sha256`, not the lines.
- `--benchmark` takes a `zig-browser-benchmark/2` file and may be repeated. It is refused without the paired report that has the same correctness hash and executables, if it does not time exactly the pages that report allows, if a planned round is missing, or if it hides a wrong result. Percentiles and intervals are worked out here from the samples. Every page has its own row with the number of right and planned rounds; a row with a wrong round says `failed`. Files are never pooled, and there is no overall score. The table says when others used the machine.
- `--wpt` takes the `zig-browser-wpt` scorecard, schema 4, with its gate. The committed baseline is what an earlier run produced, not a new run.
- The table goes to standard output, the full result with every paired and authored row to `--json`.

Every row says what it compared: an authored case (Zig only), Chrome on the same machine, an upstream standard file, or the human and agent routes of our engine. These classes are never added together, and there is no overall percentage. A class without input is "not measured".

A paired table is called complete only if it has every page and slice that `zig-browser-paired` plans in this tree and no error. Otherwise the table says INCOMPLETE with the number of errors and the missing rows. Rows that are equal but the same without input have the column `input-indep` and are not in `equal`.

Totals and hashes are worked out again from the rows. The program refuses fixtures (`"synthetic": true`), reports in an older or unknown format, totals or hashes that do not match, duplicate rows, rows and comparisons the runner cannot produce, incomplete runs, runs with an altered page, any Chrome or Test262 revision but the pinned one, a passing wpt gate with a blocking counter above zero, and runs that disagree. If one file is refused, it says why, writes no scoreboard and exits with 1. Slices that the paired runner adds later appear under their own names; other new members of a file are listed by path as not read.

`scoreboard_sha256` is the SHA-256 of the JSON file with those 64 digits set to zero.

`zig build audit` runs the format check, the tests and the freestanding build, and builds the program.
