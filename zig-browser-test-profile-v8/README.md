# Pure Zig browser test profile

Run from this directory, beside the project components, using Zig **0.17.1**:

```sh
zig build                                           # native ReleaseSafe audits
zig build test-profile -Dchromium=/absolute/path/to/chrome-headless-shell
zig build test-profile -Dchromium=/absolute/path/to/chrome-headless-shell -Dstrict=true
```

Pin Chromium **158.0.8127.107**, the default for `-Dchromium-version`.
Use an existing writable Zig global cache with the ancestor packages already
fetched; `ZIG_GLOBAL_CACHE_DIR` can point at that cache. The profile asks no
version resolver or package manager to install browsers. It builds fresh
ReleaseSafe inputs into its own install prefixes. Existing Zig component build
caches are reused; installed executables from sibling projects are not.

| Step | Evidence |
| --- | --- |
| `test-native` | Native HTML, CSS, JavaScript and styled-runtime audits, then test-driver unit checks. |
| `test-chromium` | 230 real Chromium comparisons in distinct HTML-tree, CSS computed-display and JS primitive/scoping lanes. |
| `test-html-attributes` | Optional, separately enrolled Chromium DOM attributes/namespaces and native byte source spans. Gaps are diagnostic unless strict. |
| `test-test262` | Exact hash-pinned, licensed Test262 slice through the local native assertion adapter. With Chromium supplied, also run the pinned upstream tests in the browser and compare the enrolled decimal semantics. |
| `test-wpt` | Chromium test/reference pixels for the pinned WPT case and native diagnostic or native pixels when the local adapter supports it. This is not official wptrunner. |
| `test-profile` | All of the above, including HTML attributes, with separate results, not a blended percentage. |

Each invocation writes `zig-out/parity/<mode>/summary.json`; individual
browser/standards reports are saved beside it. The diagnostic profile can
succeed as a command and report **incomplete** when prerequisites are missing
or an explicitly recorded portion of the spec is unsupported. Unexpected
paired mismatches or unexpected upstream fixture failures fail the command.
Use `-Dstrict=true` to additionally fail when any enrolled result is unsupported
or not-run. Neither success mode claims coverage beyond these fixtures.

Python 3 is a **test-only** driver. Set `-Dpython=...` if needed. The WPT
diagnostic uses Pillow and the pinned case; optional test-only Inkscape is
selectable with `-Dsvg-rasterizer=/absolute/path/to/inkscape`. The production
HTML, CSS, and JS runtime still runs entirely in Zig. No browser sandbox
settings are changed or bypassed. Browser workloads load only trusted,
locally authored or hash-pinned fixture content.


## Upstream HTML tree suite

    zig build test-wpt-tree -Dchromium=/absolute/path/to/chrome-headless-shell

This separate lane reads the maintained WPT HTML tree-construction data
rather than using only project-authored fixtures. Reports preserve exact
upstream expected results, independent Chromium results, first difference
and out-of-scope modes. It returns nonzero on real differences. The previous
profile keeps its existing enrolled scope. See the standards fixture
manifest and WPT-tree documentation for provenance and projection limits.

## Extended regression gate

    zig build test-extended -Dchromium=/absolute/path/to/chrome-headless-shell -Dsvg-rasterizer=/usr/bin/inkscape

This additionally checks the pinned WPT tree fixture slice, Chromium
HTML holdout, and Chromium CSS geometry against a per-case frozen
checkpoint baseline. New mismatches fail even if more cases improve
overall. Changed or dropped cases, an unavailable enrolled result, and
Chromium disagreement with upstream expectations fail rather than being
treated as expected gaps. Existing gaps remain visible as incomplete,
never passes. Strict mode fails on any remaining enrolled gap. Explicit
out-of-scope WPT cases are counted separately, not part of strict scope.
The standalone `test-wpt-tree` diagnostic still exits nonzero for any
measured native mismatch. Do not add separate lane counts together as
coverage of a standard.

Checkpoint 10 also enrolls the 15 flat sizing tests and 192 seeded
radix-conversion comparisons as hard gates. The prior lockfile is retained
for review; the current lock includes every verified newly passing case.
