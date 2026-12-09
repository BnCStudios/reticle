# Next ten-site blocker rounds

The identical **top-level-only archive is still 0/10**. A separate reprovisioned
CSS profile now produces one verified static first frame on
https://threejs.org/examples/webgl_geometry_cube.html. This is not a successful
WebGL demo. JavaScript is disabled, the scene is not created, and the correct
result is a black viewport.

| Zig | Pinned Chromium |
| --- | --- |
| ![Zig black static frame](Three-scripts-off-Zig.png) | ![Chromium black static frame](Three-scripts-off-Chromium.png) |

Both images are actual engine output, and all 1,024,000 RGB pixels match.
Both got the same preserved HTML and the same separately fetched CSS at its
original URL on a loopback-only profile. This is not a score for the original
online benchmark. [Pixel/asset proof](three-static-pixel-proof.json).

Successive verified blockers on that profile were missing fixture CSS,
overscroll boundaries, cursor and text-transform, proof of absence for unused
controls, and finally standards body layout. Live script, WebGL and external
resources are outside this proof.

- https://github.com/ now loads six explicitly pinned anonymous stylesheets,
  and correctly makes no request for href-less placeholders. The seventh real
  stylesheet would make the CSS total 1,062,395 bytes, 13,819 bytes over the
  certified 1 MiB cap; the page still emits no frame. The archived input is
  unchanged; CSS bodies are pinned separate public captures.
- https://www.openstreetmap.org/ still emits no frame. The precise blocker is
  a visible scripts-disabled fallback containing a resource that was not
  provisioned. The patch proves actual fallback rendering in a bounded
  independent case, not by suppressing the archived fallback.
- https://www.mozilla.org/en-US/ still reaches active font-face after all five
  explicit CSS routes. https://getbootstrap.com/docs/5.3/examples/dashboard/
  still stops at the table rule. https://tailwindcss.com/docs/installation/using-vite
  still hits cascade layers or feature-query handling, depending on profile.

[All ten top-level replay records](all-ten-top-level-final.json) ·
[Enriched metrics](enriched-final.json) ·
[GitHub initial pin proof](github-four-pins-final.json) ·
[GitHub extended route audit](github-longer-replay-final.json).

Two additional enriched replays reached beyond fixture 404s without editing the
archived HTML. https://react.dev/ served its actual stylesheet, then the
admission proof rejected a sheet-wide cursor/feature-query combination even
though the relevant media branch is inactive at 1280px. https://vercel.com/
served its first two captured stylesheets; their 1,123,178-byte aggregate exceeds
the 1 MiB certified cap. Neither produced a frame. [Exact URLs and evidence](react-vercel-enriched-final.json).
