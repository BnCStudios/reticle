# All-file WPT HTML parser corpus

This lane inventories every checked-in `*.dat` file under
[`html/syntax/parsing/resources`](https://github.com/web-platform-tests/wpt/tree/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/html/syntax/parsing/resources)
at WPT commit `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, not an
allowlist of files or fixtures. Every available file is matched to its Git
blob ID and reports a SHA-256; every available record has a stable
filename/ordinal and hash of exact test input bytes. File absence does
not become an empty test list or a pass. The pinned complete checkout is
the source of test inputs under the upstream license.

The **execution scope is narrower than the inventory**. The runner uses
`snapshot-dom` and real pinned Chromium's inert `DOMParser`, scoring each
tree against both the other engine and the projected upstream expected
tree. It checks element and text rows, parentage, namespaces, and
attributes. It intentionally does not execute script in input fixture
markup. Fragment tests, explicit scripting-on inputs, resource-capable
or unapproved markup, unsafe/scripted data files, and expectations that
cannot be projected are listed as exclusions, not counted as passes.
Each record also carries independent fragment and script-mode flags,
which can overlap its primary disposition. Untagged upstream records
normally specify both scripting modes, but this lane exercises only
detached, scripting-disabled parsing.

The projection does not compare parse errors, comments, doctypes,
processing instructions, HTML DOM APIs, or template content. It is not
an official `wptrunner` invocation or a claim of broad WPT, HTML, or
full-browser coverage. The earlier 110-case smoke lane is retained for
continuity, not combined with this denominator. Chromium differences
against upstream are reported separately from Zig differences, so a
reference discrepancy cannot be presented as a Zig failure or pass by
itself.

## Re-run

From workspace root with ReleaseSafe `zig-html-tree` installed:

    python3 -B zig-browser-compliance-v5/standards/wide_html.py \
      --source /path/to/pinned-wpt-git-checkout \
      --source-files /path/to/same-revision-extracted-wpt-archive \
      --zig /path/to/zig-html-tree \
      --chromium /path/to/pinned-chrome-headless-shell \
      --output /path/to/wide_html_report.json

`--source-files` can be omitted for a complete Git object store. For
a partial clone, it supplies the recovered archive; the pinned Git tree
still controls inventory, and the commit's Git blob hashes still have
to match. Alternatively use `--blob-cache` for verified blob bodies
stored by Git blob SHA. This runner never triggers Git lazy network
fetches. Missing data, integrity/format errors at file level, and
eligible cases that could not run return 2. Known differences or scope
exclusions return 1. The JSON report is written on either result.

Protocol-only tests can run without Chromium:

    cd zig-browser-compliance-v5/standards
    python3 -B -m unittest wide_html_test

## Verified checkpoint

At Chromium 158.0.8127.107, all 62 pinned files and all 1,973 upstream
records were inventoried without missing files or integrity failures.
Of 1,109 eligible records compared, Zig matched Chromium in 905 and the
upstream tree projection in 904. Chromium matched the upstream
projection in 1,105. Four reference disagreements in
`search-element.dat` are reported individually; no eligible cases were
unrun. The remaining 864 records have explicit excluded dispositions.
