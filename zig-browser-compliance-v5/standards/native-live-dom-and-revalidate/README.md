# Live parser rendering and conditional linked CSS

The live parser mode feeds the parser's final local document to the native style and paint stages without serializing or reparsing it. It does not permit external scripts, network-backed parser activity, or persistent actions. Default profiles remain scripts off. Run the installed controls in [parser_live_render.py](../../../zig-browser-styled-runtime-v3/tests/parser_live_render.py).

The optional conditional loopback journey reloads its document, then revalidates previously accepted linked CSS for the exact route and representation. The [paired native and Chromium journey](../../../zig-browser-styled-runtime-v3/tests/conditional_journey.py) checks the stylesheet sequence `200 → 304 (no body) → 200`, applied CSS, navigation history, and rollback. Unsolicited or mismatched validators do not replace the current frame; no fetch is granted to live-parser or archive ranges by enabling this option. This is a limited local HTTP profile, not general web-cache compliance.

The separate [Test262 receipt](../native-js-array-like-wide/receipt.json) distinguishes 52 genuinely newly passing originals from 53 already-passing, newly measured originals. No CSS, HTML tree, or archive-page count is added by the authored live rendering and transport controls.
