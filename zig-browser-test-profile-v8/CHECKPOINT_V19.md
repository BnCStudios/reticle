# Zig browser checkpoint 19: linked stylesheets and head noscript recovery

## First stylesheet loading capability

A user-selected local HTTP fixture origin now permits the desktop snapshot
and the stable document renderer to retrieve linked CSS through Sluice, with
no HTML rewriting and no new dependencies. The pure intake receives an
explicit loader callback. Without a loader, a linked sheet still rejects
rather than silently disappearing. Each fetched sheet is parsed separately,
then rules are composed in document order. Media applicability is evaluated
before this limited smoke loader makes a request, not as a claim about
Chromium's preload timing.

The initial stable document captures immutable stylesheet bytes in its
own arena. Later actions use only the page's snapshot, no socket or
retained authority. Losing or invalid resources are surfaced rather
than publishing a different frame. The older scripted mode is unchanged.

The capability can only issue local same-port path GETs inside the
already selected loopback fixture origin. It accepts a narrow relative or
root-relative ASCII .css path. It will not follow redirects or accept
absolute or scheme-relative links, traversal segments, encodings/queries,
credentials, CORS/referrer overrides, alternate/title styles, or integrity
requirements it cannot implement. Active visible linked sheets share the
existing 16 KiB CSS budget and a four-link count. Unsupported encodings,
MIME, nested @import, and links relying on a base URL fail explicitly.
General external resource loading remains out of scope.

Eight local authored cases compare the same served HTML and CSS bytes
against pinned Chromium. They cover order, relative/root links, media,
disabled sheets, inline overrides and !important. Each checks the
actual emitted action rectangle and the independently inspected Burin
paint. The previous build denied the external sheet on every case. A
separate stable transaction test checks that an action retains captured
CSS and never refetches it. Denial tests check actual request paths and
no partial frames.

Primary references: [HTML stylesheet links](https://html.spec.whatwg.org/multipage/links.html#link-type-stylesheet)
and [CSS cascade order](https://www.w3.org/TR/css-cascade-5/#cascade-order).

## HTML head recovery

The browser tree now handles the scripting-disabled in-head noscript
insertion mode. On the same 15 pinned safe WPT fixtures, agreement with
both upstream and Chromium improved **10 → 15**. The six separately authored
Chromium controls improved **2 → 6**. Three resource-capable cases remain
excluded. Frozen broad document and fragment projections remain unchanged.
See [HTML evidence](../zig-browser-html-oracle-v6/NOSCRIPT_V19.md).

The ten earlier live sites were not rerun or counted here. Bootstrap and
Three.js need additional real resources and layout features, and passing a
controlled localhost stylesheet does not demonstrate that either full site
renders. CSS/JS/HTML compatibility remains scoped to the executed tests.

## Broad CSS evidence

Two newly executed full shards (8 and 9) add 318 distinct exact pinned
WPT leaf reftest pairs. Ten satisfy the upstream rendering relationship in
both browsers, and Zig explicitly reports 308 unsupported. One Chromium
case errored and is reported separately in its shard. The cumulative
inventory joins these two reports and the v19 shard-0 regression rerun
with the preserved v18 run of shards 1–7. Do not treat that cumulative
inventory as a complete rerun or the count as a parity percentage.
CSS testharness, resource-bearing reftests, and other excluded tests
are not scored by this adapter.

## Reproduce

Run zig build audit -Doptimize=ReleaseSafe -Dcpu=baseline in
zig-browser-styled-runtime-v3, and rerun the linked_css_v19.py proof with
the pinned Chromium executable and the old/new styled executables.
Run html_noscript_v19.py with the pinned corpus and portable old/new
tree executables. Use the other test-profile targets independently.
