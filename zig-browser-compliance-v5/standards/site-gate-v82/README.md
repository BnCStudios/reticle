# Ten unchanged site captures and offline Dashboard replay

These are two different gates. The ten-site comparison uses the byte-pinned
v17 HTML documents and their original 1280×800 reference PNGs. Its Zig
entry point receives the top-level HTML only, with scripts disabled; remote
stylesheets are not synthesized. A rejected row is never counted as a
screenshot or match. The original Chromium PNGs are historical live
references, not a same-input differential for this top-level-only mode.

The separate Dashboard replay uses the **same** captured document as the
ten-site roster and its two archived CSS payloads, in authored order. Exact
hashes are checked before a bounded loopback HTTP server is started. A
sandboxed Chromium uses local route fulfillment from the same three pins,
with scripts, service workers, and egress disabled. Chromium must match both
prior archived scripts-disabled reference PNGs. A Zig visual is emitted only
if the native CLI succeeds and its SVG passes the existing safety, viewport
and non-flat-raster checks. The pair is Chromium left and Zig right, and the
report records how many RGB pixels differ. This is not a live-site or
interactive-browser parity claim.

## Final integrated result

All ten top-level-only site outcomes were unchanged by the final v82
renderer, SHA-256 51e5f52adc7f840186c0342c973559e3f8f617d13f5d65fad1751b79ee619beb.
All ten refused unsupported linked stylesheets and none produced a native
image. The separate Dashboard route performed the same three requests as
v81 and moved from normalized rule 258 / byte 17726 to 339 / byte 21436:
43 → 46 rules admitted and 213 → 291 conservatively proven absent.
Dashboard still returned zero frame bytes, so no visual pair is claimed.

## Usage

From the browser workspace with both prior archive folders:

```sh
python3 -B site-comparison-v23/replay.py --verify-only
python3 -B site-comparison-v23/replay.py --zig "$BASELINE" --out base --desktop-only
python3 -B site-comparison-v23/replay.py --zig "$CANDIDATE" --out next --desktop-only
python3 -B compare-top-level.py base/observations.json next/observations.json
python3 -B dashboard-pair.py --project "$PWD" --baseline "$BASELINE" \
  --candidate "$CANDIDATE" --chromium "$PINNED_CHROMIUM" --out dashboard
python3 -B recover-held-assets.py --project "$PWD" --pins historical-pins.json
```

The local availability search checks candidate sizes and SHA-256 inside
named browser capture/checkpoint paths, including bounded ZIP and gzip
members. It never reads client browser caches or connects to public sites.
Of 24 exact historical stylesheet URL pins, the available captures
verified two Dashboard payloads, and no newly recovered body. The ten
original documents and ten original reference PNGs independently verified
against the original manifest. The linked Dashboard Chromium reference
matches both previously held screenshots byte for byte.

## Measured follow-on: inset table stripes

The next linked Dashboard obstacle in the width candidate is normalized
rule 339, byte 21436, with a bounded box-shadow implementation missing.
Its corresponding raw stylesheet rule starts at byte 24103. Under the
same pinned offline Chromium frame, .table>:not(caption)>*>* matches 85
cells. Forty cells use a black inset shadow at 5% alpha, 45 resolve to
transparent, and all 85 have a computed white background. Interior probe
pixels (345,226) and (345,256) distinguish the visible stripe (242,242,242)
from white (255,255,255). The rule therefore cannot be treated as absent
or ignored as visually inert.

inset-shadow-authored.* is a separate four-node, reference-only guard for
full-spread and partial-spread inset coverage, nested variable overrides,
border clipping, child foreground and hit target preservation. It is not
a Zig pass or official CSS suite credit.
