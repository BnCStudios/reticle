# Paired Chrome comparison

Runs the same authored pages through the pinned Chrome for Testing headless shell and our engine, on one machine and over one protocol, and writes one JSON report. A second program times them.

```sh
zig build paired -Dchrome=/path/to/chrome-headless-shell -Dout=/path/to/report.json
```

- Static pages (`src/pages`) are compared by document, computed style, boxes and pixels.
- Interaction pages (`src/interactions.zig`, `src/text_interactions.zig` for editing text and `src/control_interactions.zig` for what else controls do) receive the same `Input.dispatchMouseEvent`, `Input.dispatchKeyEvent` and `Input.insertText` messages, each sent after the last was acknowledged. Compared afterwards: the event log the page kept, focus, form values, address, document and pixels. Each page is also opened without any input; a row that is equal but the same without input counts as `input_independent`, not as `equal`. A difference stays a difference. The `input-unpainted-` pages have controls without a background. Text is transparent, so glyphs are not compared, except on the two `input-password-` pages and the `input-text-visible-` pages. Hover events and event coordinates are not logged. Chrome's picture of these pages is taken again until it has stayed the same for a quarter of a second, because it fades some things in; one that never stays is an error.
- `human_agent` in the report compares our engine with itself: the same task by CDP input and by its agent actions. Chrome takes no part. Pointer moves are left out, and `left_out` names the pages that have no agent run.

Only the `chrome-headless-shell` with the SHA-256 in `src/chrome.zig` is started as Chrome. It is hashed through the open file that is then started, and anything else is refused without being run.

The report has `"format": "zig-browser-paired/2"`. `slices` holds only comparisons of Chrome with our engine, and `correctness_sha256` covers only those. `human_agent` has a hash of its own; if it could not be made it has a `failure` and no hash, and the command exits with 1, but `slices` stay valid. A difference is a result and does not fail the run. Timings are diagnostic.

## Benchmark

```sh
zig build benchmark -Dchrome=/path/to/chrome-headless-shell -Dout=/path/to/benchmark.json -Dpaired-out=/path/to/paired.json
```

It makes the comparison above first and then times both browsers, only on the pages that were just shown to be equal: static pages with every slice equal, and interactions without any difference whose input stays in the document. The file names the pages left out and why. A visit counts only if it ends on the result of the comparison; otherwise it is kept without a time and the run fails.

| Row | From | Until |
|---|---|---|
| `ready` | starting a new process with an empty profile | its first reply |
| `first_page` | the same | the right pixels of one page |
| `warm_page` | sending a page to a process in use | the right pixels |
| `interaction_state` | the first input, on a page just loaded and painted | the right events, focus, address and form |
| `interaction_pixels` | the same | the right pixels as well |
| `memory_peak` | | `memory.peak` of a cgroup that holds only the browser |
| `memory_pss` | | highest PSS sum of its processes, sampled every 20 ms from their start |
| `cpu_time` | | CPU time of that cgroup |

- The driver takes the times at the first byte sent and the last byte received, and judges afterwards. Every page is loaded again for each visit, both browsers get it by the same message or before the clock starts, and the order is shuffled from `--seed`.
- Blocks alternate as ABBA, each in a new process that starts when every process of the one before has ended; a run where that cannot be seen writes no report. The blocks of one browser are also compared with each other. A row names a winner only with 20 right rounds from 4 processes for each side, an interval of the difference without zero, and a difference beyond that of each browser with itself.
- Memory and CPU time are read in runs of their own after starting, one page, every page once, and every page `--memory-passes` times. They need systemd and cgroup v2.
- Before each stretch the program checks whether others use the machine. It waits up to `--wait-quiet` seconds in all and then stops without a report, or goes on with `--busy allow` and marks the result.

The default is a first look of a few minutes that names no winners. Options after `--` set the rounds: `--cold-rounds`, `--warm-blocks`, `--warmup-rounds`, `--warm-rounds`, `--memory-runs` and `--memory-passes`; 0 leaves a part out. `-Dalter-zig` alters one timed page on our side, and the run must then fail.

The file has `"format": "zig-browser-benchmark/2"` and holds raw samples without percentiles. `zig-browser-scoreboard` works them out and needs the paired report beside it.
