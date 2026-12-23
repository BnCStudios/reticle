# browser2dot0: pure Zig browser engine

This branch is the experimental AI-first Zig engine. It holds two engine lines that share no engine code:

- **v3/v4** (`zig-headless`, `zig-browser-style`, `-layout`, `-js-core-v4`, `-js-dom-v4`, `-styled-runtime-v3` and others) is the older line. The upstream WPT and Test262 counts below belong to it.
- **v2** (`zig-browser-engine-v2` and the `html-v2`, `css-v2`, `js-v2`, `layout-v2`, `render-v2`, `dom-runtime-v2`, `storage-v2`, `devtools-v2`, `font-v1`, `media-v1`, `net-v1` and `svg-v1` packages it is built from) is where current engine work happens. It has no upstream WPT or Test262 count yet.

## v3/v4: pinned upstream inventories

| Scope | Verified / pinned inventory | Coverage |
|---|---:|---:|
| CSS WPT variants | 3,030 / 40,514 | 7.48% |
| JavaScript Test262 original files | 11,638 / 53,832 | 21.62% |
| HTML tree-construction cases | 1,956 / 1,973 | 99.14% |
| Archived desktop sites yielding an original first frame | 2 / 10 | 20% |

These counts were recorded on 2026-12-12 in [this receipt](zig-browser-compliance-v5/standards/native-live-dom-and-revalidate/receipt.json). They describe the engine of that day: the root audit does not re-run them, and the engine has changed since. `git grep -l pinned_suite_counts` lists every receipt with suite counts, and [`zig-browser-test262-v1`](zig-browser-test262-v1/README.md) measures Test262 on the current engines with its own rules. The counts above cover frozen inventories, not browser-wide parity, and say nothing about v2.

## v2: authored cases

[`zig-browser-wpt-v2`](zig-browser-wpt-v2/README.md) has 179 cases written for this repository, and its [baseline](zig-browser-wpt-v2/src/baseline_scorecard.json) records all 179 passing. Despite the package name they are not upstream WPT: the baseline records 0 upstream files executed and 0 Chromium comparisons.

`zig-browser-paired-v1` compares v2 with a pinned Chrome. It runs only when given that Chrome, so the audit covers its tests, not the comparison.

## Running the gates

Zig 0.17.1, from the repository root:

```sh
zig build audit-map              # list every package gate
zig build test-css-v2            # run one gate
zig build audit -Dvendor-dir=DIR # run every gate in order, stopping at the first failure
zig build audit-each -j1 -Dvendor-dir=DIR # run every gate and report every failure
```

Gates run offline. `DIR` holds the unpacked pinned Burin, Sluice, Sinebar and Caisson packages, each in a directory named after its hash in `build.zig.zon`; it defaults to `zig-pkg`. Only packages with those dependencies need it. Some gates also need `python3` or `node`. The `styled-runtime` gate needs the pinned Noto Sans; name the files with `-Dfont-regular=PATH -Dfont-bold=PATH` when they are not installed in the system directory.

A new package, at any depth, needs one line in [`audit_registry.zig`](zig-browser-release-gates/audit_registry.zig); until it has one, `zig build audit` fails.
