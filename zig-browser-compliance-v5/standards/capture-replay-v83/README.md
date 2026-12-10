# Expanded certified stylesheet replay

The explicitly expanded, static capture profile can admit up to 32 named stylesheet identities and up to 32 active authored stylesheet occurrences. A repeated identity still occupies a stylesheet position and keeps document order. The default certified capture limit is still eight; the ordinary non-capture limit is four. The source, per-response and compiled-rule bounds, offline routes, origin restrictions, MIME checks and integrity policies are independent and unchanged. This is support for wider replay manifests, not permission to fetch live pages from the Zig worker.

The paired authored guard compares two unchanged 24-link inputs with 23 unique routes. The same early stylesheet repeats once. Moving only that authored repetition from the beginning to the end changes the winning color in both engines; the Zig and Chromium 100×80 RGB hashes agree for each order. The regular capture profile and the predecessor's expanded profile both refuse these inputs before network. This is not a WPT case or proof that a public page renders with assets that have not been captured.

The runtime loopback suite also covers the exact widened bound, refusal of the 33rd identity and occurrence, the unchanged compiled-rule bound and a non-allowlisted identity. Redirection of stderr to a file must preserve the first admission diagnosis as well as the final error, while also emitting no partial snapshot. The standalone CSS intake tests assert the explicit opaque RGBA schema and continue to require refusal of unsupportable translucent input.

With the directly built native baseline and candidate, the stock pinned Chromium Headless Shell, Playwright, Pillow and Inkscape available as test tools:

    python3 -B verify.py --baseline OLD --candidate NEW --chromium CHROMIUM --out expanded-rgb.json

The Python, browser and rasterization commands are evidence tools, not runtime dependencies.
