# Move 37: production fractional content-box first frame

The existing opt-in, scripts-off, fixed first-frame route now admits a single direct body inline-size container with an authored fractional pixel or percentage width. It uses the same pure Zig exact layout measurement for the prechild query proof and the final geometry receipt. A query reads the content box, not the snapped paint edge, border box, or initial viewport.

Within that branch, a narrowed direct nested fixed-width child has an integral origin and explicit width; the parent's floored content width serves only as a conservative fit limit, not a percentage basis. A nested control is limited to an empty explicit type=button with appearance:none, explicit box sizing, padding and uniform border, in the measured host only. It contributes paint and an action rectangle, not a live form engine.

The actual native snapshot CLI and pinned Chromium matched the full RGB pixels, exact content measurement, and two button action bounds in 13 authored documents. Below, equal, and above a 100.25px threshold are included, even though the widths have the same rounded pixel coordinate. Padded variants distinguish border and content, and fractional percentages resolve against the actual body content box, including a 200px body in a 400px viewport. Two layered cases verify that the earlier important rule can win only while its own guard matches. Chromium used an offline, scripts-disabled page context. Eleven explicit out-of-scope controls still refuse with no partial frame, and baseline/default routes still refuse the new documents. The preceding 14 authored container frames, 23 negative controls, and the 2,067 pinned file opt-out retention check also passed. The latter uses the same default comparison profile, not the original set of per-case WPT scoring options.

The 195-test ReleaseSafe intake suite includes an atomic frame-hit check: a failed update keeps the previously published action geometry and receipt generation. No flex/grid or named/nested host support, percentage child width, container mutations, general interactive input, production worklist, official WPT credit, or real-site render is claimed.

## Reproduce

    python3 verify.py --chromium /path/to/chrome-headless-shell --baseline /path/to/v82-renderer --candidate /path/to/new-renderer --out /tmp/result.json

Requires pinned Chromium 158.0.8127.107, the same Zig styled runtime entry point, Python with Pillow and Playwright, and Inkscape to rasterize native SVG independently. Reports contain executable hashes, which may differ across debug build environments because source paths are part of debug data.
