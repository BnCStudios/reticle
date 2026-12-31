# reticle-wpt

Standalone pure-Zig 0.17.1 visual-regression and micro-benchmark harness with 179 hand-written cases. It executes no upstream WPT or Test262 files and makes no Chromium comparisons. The cases cover:

- **HTML5 Parsing & Tree Construction** (`reticle-html`)
- **CSS Cascade, Specificity, Selectors L4, `@media` L4, `@supports`, Shorthands, `calc()` & Custom Properties** (`reticle-css`)
- **Layout Geometry** (`reticle-layout`)
- **SVG + Render Pixel Assertions** (`reticle-svg`, `reticle-render`: `box-shadow`, `opacity` group compositing, `radial-gradient`, `dashed`/`dotted` borders)
- **Test262-Style JS Engine, Bounded RegExp & Web Stdlib** (`reticle-js`: RFC 8259 `JSON`, `Object`, `Array`/`String`, `URL`/`URLSearchParams`, deterministic `Date.now()`)
- **DOM Runtime, MutationObserver, Focus/Tabindex & Forms** (`reticle-dom-runtime`)
- **Storage, Origin Isolation & Security Boundaries** (`reticle-storage`)
- **DevTools Protocol (CDP)** (`reticle-devtools`)
- **5 Realistic Multi-Component Full-Page Fixtures** (end-to-end HTML + CSS + inline SVG -> deterministic PNG)

## Usage

```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build run
zig build run -Djson=true
zig build run -Ddeterministic   # -Dparity is the older name
zig build update-baseline       # rewrite src/baseline_scorecard.json
zig build verify-refs -Dwpt-source=<wpt checkout> -Dtest262-source=<test262 checkout>
zig build fmt-check
zig build freestanding
zig build scaling-bench -Doptimize=ReleaseFast             # Linux; a table
zig build scaling-bench -Doptimize=ReleaseFast -- --json   # also one line of JSON for each point on stdout, and the table on stderr
```

`src/baseline_scorecard.json` must equal the scorecard the current cases produce, byte for byte; `zig build test` and `zig build run` fail and name the first differing line otherwise. After an intended change, run `zig build update-baseline` and review the diff. It refuses to write a baseline while any case fails.

Some rows carry a `related_upstream` file. It is a pointer for readers to a WPT or Test262 file on a nearby topic, not a claim that the case was derived from that file or covers what it tests. `verify-refs` checks only that each file exists at the pinned revision with the recorded blob ID, and refuses a checkout whose commit is not the pin or cannot be read (linked worktrees and exported trees included).

## Scaling benchmark

`zig build scaling-bench` times media, HTML, CSS, layout, painting, the engine and JavaScript on inputs that grow through four tiers: `Small`, `Normal`, `Max-Cap` (near a limit of the package) and `ABSURD`. [`src/scaling_plan.zig`](src/scaling_plan.zig) lists the cases and sizes, `src/scaling_inputs.zig` makes the inputs, the same ones each time. The packages run with the limits they have in a page.

Every point has a process of its own, one after another, with 10 seconds for the input and all runs together, and 3 GiB for what the package allocates (`-Dscaling-seconds`, `-Dscaling-mib`). It stops itself there if it can. If not, it is ended 10 seconds later, or when the process has 1 GiB more, which leaves room for the input. Without these limits no point starts. `-Dscaling-only=html/` picks cases by name. The time is the median of up to 101 runs, or of one if that takes 200 ms, without making the input. The slope is the time for a thousand of N.

| Status | Meaning |
| --- | --- |
| `OK` | It finished, and the time grows about as fast as the input. |
| `CLIFF` | It finished, but since the point before the time or the memory grew as n^1.5 or faster. The exponent is in brackets. |
| `CAPPED` | It finished, but left out a part of the input without an error. |
| `REJECTED` | The package refused the input with the error in brackets. |
| `TIMEOUT`, `OOM` | It reached the limit of the benchmark. |
| `CRASH`, `LEAK` | It panicked or something else killed it, or it did not free its memory or freed it twice. Only these fail the step, and later points are not compared with them. |

A build with `-Doptimize=ReleaseSafe` checks the same inputs for undefined behavior, leaks and double frees. Its times are not comparable.
