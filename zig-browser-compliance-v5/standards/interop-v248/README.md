# v248: Tailwind's live inline measures 864px

The unchanged archived `/docs/installation/using-vite` page, two exact
stylesheets, and four pinned fonts were replayed through an instrumented
v247 renderer. The native Collector, Grid and BoxModel code measured the
actual 1,280px outer width, 912px selected grid track and centered width,
and 864px Steps content width. The implementation did not take a width
from Chromium, insert fake boxes or flatten the authored ancestor chain.

A preceding replay identified that the outer Grid is not body-owned.
The native proof now follows the real ordinary block ancestors in order,
verifies each ownership edge, and computes the content width with the
shared BoxModel before sizing the Grid. The downstream active CSS still
has 18 children and physical gaps of 24px and 40px. The archived page
still returns zero frame bytes: full row layout, bounded plan/paint
ownership, and raster certification remain held. No new score or site
credit is claimed.

On a disposable copy of v247, run
`stage-instrumented-width.py COPY --apply-to-disposable-copy`.
The script validates the exact original and derived source hashes and
refuses an already-modified copy. The four small native modules and a
textual diff are included. Build a ReleaseSafe renderer from that copy,
then run `replay-native-width.py RENDERER --html ORIGINAL --assets BLOBS
--fonts PINNED_FONTS` with the existing local receipts. The script
verifies the archived response/font bytes and standard stack before
running. It does not use the network to fetch a site or any asset.
