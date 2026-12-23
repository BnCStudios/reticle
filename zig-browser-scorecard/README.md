# Scoreboard

`zig-browser-scoreboard` builds one scoreboard from result files. It runs no browser and no tests itself.

```sh
zig build run -- --commit "$(git rev-parse HEAD)" \
  --paired /path/to/paired-report.json \
  --wpt ../zig-browser-wpt-v2/src/baseline_scorecard.json \
  --json /path/to/scoreboard.json
```

- `--commit` is required, must be a full hash and is printed as given. The input files do not record a commit, so the program cannot check that they belong to it.
- `--paired` takes a `zig-browser-paired-v1` report and may be repeated. Runs that agree confirm each other's rows and are counted once.
- `--wpt` takes the `zig-browser-wpt-v2` scorecard, schema 4. The committed baseline is what an earlier run produced, not a new run.
- The table goes to standard output, the full result with every row to `--json`.

Every row says what it compared: an authored case (Zig only), Chrome on the same machine, an upstream standard file, or the human and agent routes of one engine. These classes are never added together, and there is no overall percentage. A class without input is "not measured". There is no reader yet for the last two classes; `src/root.zig` says where the Test262 one goes.

Totals and hashes are worked out again from the rows. The program refuses unknown formats, totals or hashes that do not match, duplicate rows, incomplete runs, runs with an altered page, any Chrome but the pinned one, and reports that disagree about a slice. If one file is refused, it says why, writes no scoreboard and exits with 1. Slices that the paired runner adds later appear under their own names; other new members of a file are listed as not read.

`scoreboard_sha256` is the SHA-256 of the JSON file with those 64 digits set to zero.

`zig build audit` runs the format check, the tests and the freestanding build, and builds the program.

## Python scorer for repeated trials

`scorecard.py` scores a frozen experiment (`SPEC.json`, `RUNS.jsonl`): repeated rounds by human and agent on both engines, exact outcomes, wrong-target actions and latency ratios. The Zig program reads no such data, and `zig-browser-release-gates/validate.py` expects this script's output for gate G14, so it stays.

```sh
python3 -B -m unittest -v
python3 scorecard.py examples/synthetic-spec.json examples/synthetic-runs.jsonl
```
