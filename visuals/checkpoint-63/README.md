# Visual gut check: the same 10 sites

**Zig emitted no screenshot on any of the ten sites.** The report does not
substitute Chromium images for Zig output. Both pictured columns are explicitly
labeled Chromium: historical online reference on the left; fresh, offline,
JavaScript-disabled replay of the saved top-level HTML at 1280×800 on the right.
The text under each row records what happened in Zig.

![Sites 1–5: Mozilla, React, MDN, GitHub, Tailwind](Sites-01-05.jpg)

![Sites 6–10: Bootstrap Dashboard, Three.js, OpenStreetMap, web.dev, Vercel](Sites-06-10.jpg)

## What stopped the render

- With the exact saved top-level HTML passed directly into Zig's standalone
  snapshot path, all 10 reported `UnsupportedExternalStylesheet`.
- In the controlled offline loopback route, six pages refused the certified
  document scope **before** CSS parsing; three hit unavailable stylesheet
  resources, and one rejected a stylesheet reference format. The offline
  profile deliberately does not pretend to be a full archived resource bundle.
- Bootstrap got a separate replay with the unchanged saved HTML and its two
  held stylesheet files actually served. Chromium produced the screenshot
  below with JavaScript off. Zig fetched the files but still did not emit a
  frame. The first-frame profile stopped at `img,svg{vertical-align:middle}`.
  That is a concrete next issue, not a claim that fixing it alone will render the
  dashboard. The live chart is not expected in the scripts-disabled replay.

![Bootstrap Dashboard with held stylesheets in pinned Chromium, JavaScript off](Bootstrap-linked-css-Chromium.png)

Frozen Zig renderer SHA-256
`1f7bd1e77f75a30f4d1e1d6438aa1596e918656afe16608eb4934d6238bb1041`.
Chromium Headless Shell `158.0.8127.107`. The original reference column is
intentionally archival; there was no fresh live fetch or sign-in. The 10-site
check is a product signal, not a pixel-parity benchmark or conformance score.
