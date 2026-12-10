# Checkpoint 101: authenticate unavailable original CSS images

**1/10 whole native original site frames, target 3/10.** Bootstrap retains the same verified native PNG byte for byte. [Side-by-side at checkpoint 98](../zig-browser-compliance-v5/standards/site-first-frame-v98/bootstrap-side-by-side.png), Chromium left, Zig right. These are offline scripts-off frames, not live interaction or complete pixel parity.

- The engine now keeps a winning authored CSS background URL and preserves background color while distinguishing a verified empty offline HTTP 404 or 410 from an available, unknown, nonempty or redirected response. The optional capture proves exact document and stylesheet hashes in author order and issues at most one loopback probe per expected route. It never fetches arbitrary page-provided origins or substitutes image bodies. Authored cases include five full Chromium RGB matches and twelve atomic refusals.
- [https://www.mozilla.org/en-US/](https://www.mozilla.org/en-US/) confirms 20 exact absent offline CSS resources including the footer SVG. Under this specific authenticated replay, Zig progresses from rule 583 to 594. The linked declaration is not removed; no new native frame.
- [https://react.dev/](https://react.dev/) verifies six exact unavailable CSS images through the same capability. The unchanged original then reaches the select control's two authored hard-stop gradients. The source URLs are retained and no native React frame is counted.
- [Tailwind’s Vite guide](https://tailwindcss.com/docs/installation/using-vite) reaches rule 123 through genuine signed logical-margin layout values, ancestry proofs that preserve live descendants, and the existing HTML reference decoder applied to real CSS utility class names. The next exact selector scope is the screen-reader-only inset clip geometry.

The isolated image-profile receipts above supplement the standard all-ten scripts-off table; both are from the same exact integrated native binary. All 2,067 earlier default endpoints match byte-for-byte. CSS **2,818/40,514 (6.96%)**, JS language **8,673/53,832 (16.11%)** and HTML tree **1,952/1,973 (98.94%)** inventories remain unchanged.

[Verification](verification-v101.json) · [All ten outcomes](../zig-browser-compliance-v5/standards/site-first-frame-v101/visual-gate-report.json)
