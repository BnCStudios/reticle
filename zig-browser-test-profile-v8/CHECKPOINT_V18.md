# Zig browser checkpoint 18: bounded document input and compound CSS variables

## Transport and parser input

The styled browser uses the document parser's shared **1 MiB maximum** for
stdin, the bounded loopback HTTP transport, and each document projection
mode. Its HTTP path streams decoded bytes through the pinned Sluice client
into caller-owned memory. HTTP headers and temporary decoder storage do not
scale with the input. The HTML parse still takes a complete bounded byte
slice; this is streaming transport, not a progressive renderer.

The new path normalizes too-large documents to InputLimit and never publishes
a partial frame. Content-Length, chunked, and close-delimited local HTTP
are verified at the cap and one byte over. A truncated Content-Length fails
without a frame; local port, framing, content encoding, and content-type
restrictions are unchanged. The legacy small fixture-network caller retains
its old transport boundary. Node, depth, CSS, text, and paint limits remain
separate, as does the restriction on external resources.

An independent authored Chromium comparison renders a button after a long
UTF-8 comment, including at exactly 1 MiB, with matching native geometry,
paint and action name. It verifies the candidate against the actual old Zig
CLI as well. This is a budget/control test, not site compatibility.

## Standards parity

The Zig cascade preserves CSS token boundaries while substituting multiple
custom property references, including inside supported functional values,
and keeps inherited computed values independent of later child overrides.
The same 128 static WPT variable pairs improved **98 → 113**; all 15
recoveries were independently replayed in both engines. No lost passes and
15 cases still unsupported. A separate authored nine-case control corpus
passes. See [compound CSS variable evidence](../zig-browser-compliance-v5/standards/CSS_COMPOUND_V18.md).
No third-party runtime dependency was added.

The 25 styled CLI checks also pass with a 1 MiB POSIX thread stack;
the existing four-revision Chromium action/paint result is byte-identical.
The existing HTML and JavaScript scopes remain independent. Static CSS
reftests compare each engine with its own required reference relationship;
statistics are not an overall browser compliance score, and overlapping
cases in the variable category are not additive.

## Separate saved real-site diagnostics

No live pages were fetched for this run. The exact ten previously captured
HTML responses were replayed byte-for-byte. All seven previous input-size
rejections advanced beyond the input layer, but none of the ten produced
a native frame: four now stop at the node count, four at unsupported end
tags, and two at external stylesheets. The observations in
saved-site-replay-v18.json are diagnostic only. No public HTML is bundled,
no site was modified, and none of these counted toward spec compliance.

## Reproduce

Use Zig 0.17.1. From zig-browser-styled-runtime-v3 use
zig build audit -Doptimize=ReleaseSafe -Dcpu=baseline. The
document_budget_v18.py proof additionally takes the pinned Chromium and
built checkpoint-17 and checkpoint-18 native executables. For the enrolled
standards targets and input pins, see [UPSTREAM_V12.md](UPSTREAM_V12.md).

## Measured wide CSS scope

Shards 0–7 ran **1,214 of 4,716** eligible static
CSS pairs. 40 matched in both engines.
Native outcomes also include 1172 unsupported and
2 differing results. 3,502 were not run here.
Original CSS shard 0 and Test262 ran with identical membership and inputs;
the upstream delta reported no regressions. The HTML document projection
held at 1,107/1,109 against Chromium and the enrolled JS set held at
399/399. Results describe these adapters, not all WPT, HTML or JavaScript.
