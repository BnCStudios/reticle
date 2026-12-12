# react.dev first-frame candidate

This comparison is from a **separate, unmerged native Zig rendering candidate**, not a claimed capability of the build at the commit that adds this file. Left: pinned Chromium 158.0.8127.107. Right: the candidate's native SVG, rasterized offline without running the page in another browser. Both use the original archived React homepage and linked CSS, with scripts off, at 1280×800. The native run recorded all 41 expected loopback requests with the held asset outcomes. It emitted no frame for the tested scrolling and alternate-viewport controls; do not infer interactive, responsive, or overall parity.

- Original HTML SHA-256: `8c7b2b5af57ffa1a660a40b44e04fca442818526017c85353ff3be82f7c0287e`
- Original stylesheet SHA-256: `06357322880878857a585dd29a81d8d3d7f32875f39532d903d39557d1c96c45`
- Native ReleaseSafe candidate SHA-256: `f300bcefbe6159831c77ef553da6822ae32483e9942f5cac20c9671ca6904858`
- Native SVG SHA-256: `e7840346d8e055199485ebf7a8caa075148350e00d3846038061801dbc513e06`

See the [side-by-side image](react-side-by-side.png) and [independent comparison](compare.json). This artifact does not change this commit's site score.
