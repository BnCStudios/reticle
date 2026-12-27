# zig-browser-web-tests

Runs original web platform tests (WPT) in our browser engine and in the pinned
Chrome headless-shell: script tests, reference tests and crash tests. Linux
only. WPT is not part of this repository: supply a clean checkout of the commit
in `src/checkout.zig`, which may be sparse if it holds the directories listed
there. The runner refuses anything else, and any other Chrome.

```sh
zig build -Doptimize=ReleaseSafe        # three programs in zig-out/bin
zig build test
zig build fmt-check

zig-browser-web-tests --browser zig --zig .../zig-browser-web-tests-engine \
  --checkout /abs/wpt --engine /abs/browser2dot0 --out ours.ndjson --jobs 4
zig-browser-web-tests --browser chrome --chrome /abs/chrome-headless-shell \
  --checkout /abs/wpt --out chrome.ndjson
zig-browser-web-tests-compare ours.ndjson chrome.ndjson losses.ndjson 200
```

`--filter css/css-grid/` runs only paths that start with that text; the two
reports of a comparison need the same filter. Chrome's report stays valid until
the pinned commit or Chrome changes, so while working on the engine only the
first command has to run again.

The comparison prints a table per area, the pages that crash or hang our
engine, and what stops the tests that Chrome passes: `remove is not a function`,
in how many files, how many subtests it costs, and the shortest page that shows
it. `losses.ndjson` has every subtest that Chrome passes and we do not.

## What the numbers do not say

**The desktop browser can do less than these numbers say.** The runner plays the
host here: it answers what the engine's loader asks for (scripts, style sheets
and images) and `fetch`, all from the checkout. The window is another host with
its own limits and policy, so a page that passes here may miss a part there.

Some passes prove little. They are counted as passes, and once more in columns
of their own:

- `blank`: the page is one plain colour, so it may match its reference only
  because both are empty. `only ours` leaves out those where Chrome's page is
  blank too.
- `with error`: a script of a reference or crash test stopped with an error that
  nothing caught, and the picture was right all the same.

## How results are decided

- Which files are tests follows upstream's manifest rules. Every one of the
  areas is counted. Those that need a person, `testdriver`, a Python handler,
  HTTPS, WebSockets, printing or another viewport are `unsupported` in both
  browsers, with the reason.
- Results of testharness.js come from its completion callback through one
  script, `src/harness_report.js`, that both browsers get.
- A reference test compares two pictures of 800x600 pixels taken in the same
  browser, with upstream's `fuzzy` ranges.
- An error that no script catches fails a script test, unless the page allows it.
- `crash` means that the engine's process died from a signal, as it does after a
  panic. A process that ends in another way without a result is a failure whose
  reason starts with `no result from the process`; the comparison lists those
  apart, because the runner or the machine may be at fault.
- The server in `src/respond.zig` answers from the checkout: wrappers for
  `.any.js`, `.window.js` and `.worker.js`, `.sub.` templates, `.headers`, and the
  common pipes. Chrome gets it through a socket and has no other network.
- Ahem counts as installed in both browsers.

## Our side

Each test has a process with 1 GB of memory and 30 s of computing time, and the
engine's own clock, so the same commit gives the same `results_sha256`. All
limits are those of the browser, except the length of a console message, which
carries the results. A document that is not `text/html` fails, because the
browser shows none; `as_html` says what came out when it was read as HTML, and
counts for nothing. An
XHTML reference of an HTML test is only the yardstick, so `src/xhtml.zig` writes
it as HTML that shows the same picture (`<![CDATA[` around a style sheet, `<div/>`);
a reference that it cannot translate fails the test.
