# Scoreboard

`zig-browser-scoreboard` builds one scoreboard from result files. It runs no browser and no tests itself.

```sh
zig build run -- --commit "$(git rev-parse HEAD)" \
  --paired /path/to/paired-report.json \
  --test262 /path/to/test262-report.ndjson \
  --wpt ../zig-browser-wpt-v2/src/baseline_scorecard.json \
  --json /path/to/scoreboard.json
```

- `--commit` is required, must be a full hash and is printed as given. Only Test262 reports name the commit of their engine sources, and the table says when it is another one, also when the sources were modified as well. The other files name none, so the program cannot check that they belong to it.
- `--paired` takes a `zig-browser-paired-v1` report and may be repeated. Runs that agree confirm each other's rows and are counted once. One table holds one build: another executable of the same engine is refused, and so is a program that is the engine of one report and the `chrome_styled` side of another, even if that comparison failed. The order of the files does not matter. Its `human_agent` and `chrome_styled` members become tables of their own; one that says it failed is checked in the same way and then named without its rows. Reports for different engines (`zig.product`) stand side by side. On a slice they share, different Chrome evidence is refused, with or without input, and so is an interaction whose Chrome evidence without input is missing. If Chrome gave none in one of them (an `error` or `unsupported` row), the row is kept but marked `not_established`, and the table counts it as not comparable between the engines.
- `--test262` takes a `zig-browser-test262-v1` report and may be repeated. v4, v2 and Chrome are counted separately, and a file counts as passed only when every variant passed. The table names the slice, and a filtered run is marked as part of it with its filter; an unfiltered slice must have as many files and results as it has at the pinned commit, so changing the runner's selection means updating `sliceSize` in `src/test262.zig`. The board holds counts and `results_sha256`, not the lines.
- `--wpt` takes the `zig-browser-wpt-v2` scorecard, schema 4, with its gate. The committed baseline is what an earlier run produced, not a new run.
- The table goes to standard output, the full result with every paired and authored row to `--json`.

Every row says what it compared: an authored case (Zig only), Chrome on the same machine, an upstream standard file, or the human and agent routes of one engine. These classes are never added together, and there is no overall percentage. A class without input is "not measured".

A paired table is called complete only if it has every page and slice that `zig-browser-paired-v1` plans in this tree and no error. Otherwise the table says INCOMPLETE with the number of errors and the missing rows. Rows that are equal but the same without input have the column `input-indep` and are not in `equal`.

Totals and hashes are worked out again from the rows. The program refuses fixtures (`"synthetic": true`), unknown formats, totals or hashes that do not match, duplicate rows, rows and comparisons the runner cannot produce, incomplete runs, runs with an altered page, any Chrome or Test262 revision but the pinned one, a passing wpt-v2 gate with a blocking counter above zero, and runs that disagree. If one file is refused, it says why, writes no scoreboard and exits with 1. Slices that the paired runner adds later appear under their own names; other new members of a file are listed by path as not read.

`scoreboard_sha256` is the SHA-256 of the JSON file with those 64 digits set to zero.

`zig build audit` runs the format check, the tests and the freestanding build, and builds the program.

## Python scorer for repeated trials

`scorecard.py` scores a frozen experiment (`SPEC.json`, `RUNS.jsonl`): repeated rounds by human and agent on both engines, exact outcomes, wrong-target actions and latency ratios. The Zig program reads no such data, and `zig-browser-release-gates/validate.py` expects this script's output for gate G14, so it stays.

```sh
python3 -B -m unittest -v
python3 scorecard.py examples/synthetic-spec.json examples/synthetic-runs.jsonl
```
