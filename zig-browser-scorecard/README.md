# Scoreboard

`zig-browser-scoreboard` builds one scoreboard from result files. It runs no browser and no tests itself.

```sh
zig build run -- --commit "$(git rev-parse HEAD)" \
  --paired /path/to/paired-report.json \
  --test262 /path/to/test262-report.ndjson \
  --wpt ../zig-browser-wpt-v2/src/baseline_scorecard.json \
  --json /path/to/scoreboard.json
```

- `--commit` is required, must be a full hash and is printed as given. Only Test262 reports name the commit of their engine sources, and the table says when it is another one. The other files name none, so the program cannot check that they belong to it.
- `--paired` takes a `zig-browser-paired-v1` report and may be repeated. Runs that agree confirm each other's rows and are counted once. Reports for different engines (`zig.product`) stand side by side. On a slice they share, different Chrome evidence is refused. If Chrome gave none in one of them (an `error` or `unsupported` row), the row is kept but marked `not_established`, and the table counts it as not comparable between the engines.
- `--test262` takes a `zig-browser-test262-v1` report and may be repeated. v4, v2 and Chrome are counted separately, and a file counts as passed only when every variant passed. The table names the slice; an unfiltered slice must have as many files and results as it has at the pinned commit, so changing the runner's selection means updating `sliceSize` in `src/test262.zig`. The board holds counts and `results_sha256`, not the lines.
- `--wpt` takes the `zig-browser-wpt-v2` scorecard, schema 4. The committed baseline is what an earlier run produced, not a new run.
- The table goes to standard output, the full result with every paired and authored row to `--json`.

Every row says what it compared: an authored case (Zig only), Chrome on the same machine, an upstream standard file, or the human and agent routes of one engine. These classes are never added together, and there is no overall percentage. A class without input is "not measured". There is no reader yet for the last class.

Totals and hashes are worked out again from the rows. The program refuses unknown formats, totals or hashes that do not match, duplicate rows, incomplete runs, runs with an altered page, any Chrome or Test262 revision but the pinned one, a passing wpt-v2 gate with a blocking counter above zero, and runs that disagree. If one file is refused, it says why, writes no scoreboard and exits with 1. Slices that the paired runner adds later appear under their own names; other new members of a file are listed by path as not read.

`scoreboard_sha256` is the SHA-256 of the JSON file with those 64 digits set to zero.

`zig build audit` runs the format check, the tests and the freestanding build, and builds the program.

## Python scorer for repeated trials

`scorecard.py` scores a frozen experiment (`SPEC.json`, `RUNS.jsonl`): repeated rounds by human and agent on both engines, exact outcomes, wrong-target actions and latency ratios. The Zig program reads no such data, and `zig-browser-release-gates/validate.py` expects this script's output for gate G14, so it stays.

```sh
python3 -B -m unittest -v
python3 scorecard.py examples/synthetic-spec.json examples/synthetic-runs.jsonl
```
