# v246: two detached native browser proofs

This checkpoint changes no production code or suite score. Its two labs
make the next implementation boundaries reproducible without shipping
third-party page, script, or pixel bytes.

* **Three.js startup discovery.** The frozen original and real Zig DOM
  parser feed a typed authored-declaration roster. It recognizes the inline
  import map and maps the first explicit namespace import to
  `/build/three.module.js`, keeping the actual remaining script opaque.
  Five ReleaseSafe tests pass. The lab does not fetch, link, or execute
  any script or claim a page render. See `three-startup/SCOPE.md`.
* **React-style color composition.** For the same measured rounded owner,
  bitmap and solid-only paint require distinct fixed-point rounding after
  actual coverage is known. Native Zig matches 18,522 eligible captured
  pixels across black, white, and colored mattes; it refuses 270
  partial-inset points while preserving the two exact endpoints.
  Coverage and owner color are measured external test inputs, not an
  antialiasing implementation. No CSS admission or page frame is inferred.

To reproduce the matte proof, generate separate `stack-all` and
`matte-{black,white,blue}` directories in one capture directory.
`capture-matte-sources.py SHELL PNG stack-all` makes the transparent
r=0 and r=16 witnesses; `capture-mattes.py SHELL PNG OUTPUT NAME` makes
each opaque matte. The capture scripts need pinned sandboxed Chromium and
the exact upstream light PNG; the runners check their hashes. Then run
`verify-mattes.py --captures DIR --zig ZIG`. The verifier checks the
recorded raw-pixel hashes and stages them only in temporary storage.
