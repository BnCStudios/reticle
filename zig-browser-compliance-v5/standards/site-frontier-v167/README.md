# Checkpoint 167: boxless DOM wrappers and extended Grid edges

- Homepage at https://www.mozilla.org/en-US/: product-card Grid geometry
  now handles the actual negative edges, adjoining block overlap, and two
  positioned pseudo-elements. Four paired responsive CLI rasters are
  identical to Chromium. The separate resource control proves that a pinned
  404 yields no image without removing the generated box, and a 403
  refuses. The actual archive now reaches UnsupportedDisplay on a child
  item; it does not produce a complete native frame.
- Vercel: a bounded display:contents stage preserves DOM ancestry and
  inheritance while moving the real boxes to the used layout parent. It
  refuses focusable or paint-bearing wrappers and unsupported layout cases.
  Known-invalid inline CSS identifiers use scoped error recovery, without
  throwing away syntactically valid but unsupported declarations. The
  unchanged alternate-profile site now reaches a blend property in its
  original inline CSS and emits no native frame.

Verified 1/10 unchanged original offline, scripts-off first frames.
Both Bootstrap hashes and all 2,067 prior retained replay results held.
Integrated ReleaseSafe: 338 cascade, 350 intake, 113 layout. The independent
four-site audit and 13 verification controls pass. Pinned counts unchanged:
CSS 7.23%, JS 17.18%, HTML tree construction 99.14%. Authored RGB controls
do not count as archive frames, and first frames do not establish parity.
