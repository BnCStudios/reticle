# Zig browser compliance: 500 reproducible development cases

Five lanes of 100 stable IDs each: JavaScript semantics; JavaScript
limits and error behavior; CSS cascade and HTML context; independent
CSS reference; integrated CSS/JavaScript page actions. Each case has
one status and an independent evidence class. A stage failure, missing
binary, timeout, or invalid report cannot increase the pass count.

## Run

From this folder, with Zig 0.17.1 and the existing pinned Burin/Sluice
package cache available:

    python3 -B -m unittest test_runner
    python3 -B run.py --build /path/to/zig --output results.json
    python3 -B report.py results.json dashboard.html

To re-run with already installed Zig executables, omit --build.
Node and lxml are development-only oracles, not product runtime
dependencies. See the evidence labels for what was independently compared.
The optional --chromium switch accepts a trusted local browser path; no
sandbox-disabling or access-control bypass is supported.

Exit 0 means there were no unexpected disagreements or missing evidence,
not that there were zero known limits. Exit 1 means a case failed.
Exit 2 means at least one result could not run or be verified.
With --require-browser, exit 3 means the 100 independent CSS browser cases
are not all actual paired passes. A selector reference cannot satisfy that gate.

Do not read the total as a percentage of all CSS/ECMAScript standards. This
is an authored test suite for the declared browser subset. Separate upstream
enrollment, when available, preserves pins and source attribution:
[WPT test suite design](https://web-platform-tests.org/test-suite-design.html)
and [TC39 Test262](https://github.com/tc39/test262).

Use `python3 -B diff.py results.json fresh.json` to compare an accepted
baseline to a subsequent run. A changed case identity, unexpected failure,
or loss of a previously available independent reference blocks the comparison.
Upgrade in reference evidence is not credited as a new case.

## Baseline result

ReleaseSafe verified 456 passes and 44 known gaps, zero unexpected
failures and zero not-run original cases. The 100 CSS reference results
are independently authored XPath selector projections, not rendered
reference tests or browser conformance. The 100 integrated cases include
10 real controlled HTTP loopback runs. Three case failures reproduced
against checkpoint 04, tracing to two source defects that are fixed here.

The curated, unmodified Test262 slice and pinned WPT candidate are described
in standards/README.md and deliberately excluded from the 500. The
native Test262 adapter produced 3 passes and 4 known gaps; the pinned WPT
test and reference were provenance-verified, not executed.

To independently rebuild and compare a delivered ZIP from this directory:

    python3 -B verify_bundle.py /path/to/zig-browser-checkpoint-05.zip /path/to/zig

A source rebuild uses Zig 0.17.1 and the pinned cache for the existing
Burin and Sluice libraries. Reproduction of the saved case-level report
also requires the same reference type (Node and lxml on this run); if an
actual browser is installed and used instead, compare a fresh report using
diff.py rather than treating the evidence change as byte-for-byte equality.


## Chromium acceptance target

Use [CHROMIUM.md](CHROMIUM.md) and the separate Chromium-only command for
HTML/CSS/JS compatibility. The fixed 500-case development baseline in this
file remains useful but cannot satisfy that acceptance gate.
