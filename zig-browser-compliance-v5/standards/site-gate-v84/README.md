# Pinned site replays

The ordinary site gate sends the same ten original archived top-level
responses to the native renderer at 1280×800, with no synthesized assets or
scripts. It reuses the original v17 references; the original live screenshots
are not equivalent to an offline response-only differential.

The held Dashboard test instead uses the identical archived document and its
two pinned stylesheet bodies. At 1280×800, script-disabled Chromium matches
both historical exact screenshots. The additional 390×800 responsive lane
uses a separately saved v83 Chromium PNG digest, checks the exact same
payloads at the intended URLs, blocks egress and scripts, and must not be
read as an original ten-site mobile capture.

The Three.js replay obtains the identical historical 1,403-byte stylesheet
from official immutable upstream commit
9bf6d406a111e04d3cd7bb0bf772e5f575842420, as verified against earlier exact
SHA-256 and Git blob. In this restricted scripts-disabled profile an
all-black 1280×800 background is expected. A frame is not evidence of
WebGL/JavaScript support or a new full-site render.

The full Dashboard reference records layout/hit landmarks and pixel hashes
for header, sidebar, main and table. Chromium shows both headings, 80 data
cells, five table headers and 18 visible controls that receive interior
hits, with no visible canvas in this scripts-off state. The separate
disabled-selector control checks in particular that the first legend's
button can match the authored fieldset descendant selector while remaining
outside the native disabled state.

## Final integrated result

Renderer SHA-256 eebeabb92406f207cdcf6afad00e7546e07e3786fe73bae348a485ce179496c5
was checked before and after all four fixture runs. All ten original
top-level-only outcomes retain UnsupportedExternalStylesheet and emit
zero content images. The linked desktop Dashboard advanced from normalized
rule 509 to 589 (byte 66523), admitting 75 rather than 59 rules. The
independent narrow Dashboard advanced from 318 to 382 (byte 58645),
admitting 69 rather than 53. Both used the same three exact routes
in the same order, reached the unsupported button-group selector,
and returned zero frame bytes. The restored Three.js scripts-off
background remained pixel-identical; no interactive cube or meaningful
new page image is claimed.

## Reproduction

Use the prior v82 Dashboard driver, v83 Three.js replay, archived response
folders, and original pinned headless Chromium shell. The optional
responsive gate is:

    python3 -B dashboard-responsive-replay.py --project "$PWD" \
      --baseline "$BASELINE" --candidate "$CANDIDATE" \
      --dashboard-tool "$V82_DASHBOARD_TOOL" --chromium "$PINNED_CHROMIUM" \
      --out "$RESPONSIVE_OUT"

No raw capture bodies or images are staged here.

Two exact stylesheet frontiers were checked separately in Chromium. Both
visible dropdown carets generate an 8 × 4 px box. Keeping each box and
hiding its paint changes 40 RGB pixels at either viewport; removing the
generated box changes 2,745 pixels at 1280 px and 155,828 at 390 px after
transitions settle, showing layout changes rather than just missing marks.
The authored inline-flex button group is a direct flex item in both
archived frames and blockifies to flex. The standalone normal-flow
positive control retains inline-flex. These are reference observations,
not native parity claims.

The next button-group state selector has 12 arms. Chromium matches none
initially at either viewport; hovering Share activates one and raises
its z-index to 1, while holding a press activates three. This separate
offline control never releases a click onto the target. It guards the
scope of any proof restricted to a fresh frame.
