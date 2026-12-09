# Checkpoint 63: layout, collections, and HTML tokenizer correctness

| Frozen reference suite | Verified | Change | Retained |
| --- | ---: | ---: | ---: |
| CSS WPT original variants | 2,428 / 40,514 (5.99%) | +20 | 2,408 / 2,408 |
| JavaScript Test262 standalone files | 7,084 / 53,832 (13.16%) | +628 | 6,456 / 6,456 |
| WPT inert HTML tree records | 1,810 / 1,973 (91.74%) | +47 | 1,763 / 1,763 |

These are separate pinned test populations, not full browser, HTML, or Web API
compliance. Authored controls, harness self-tests, refusals, unrun cases, and
Chromium reference disagreements are not scored.

* **CSS:** Bounded `stretch` keyword box sizing adds five original render passes.
  Legacy line clamp, text-overflow parsing, and typed animation timing add five
  real original CSSOM gains and ten newly measured ones. No claim of animation
  playback, text-overflow painting, or general layout support.
  [CSS evidence](../zig-browser-compliance-v5/standards/goal-css63/release-css-progress.json).
* **JavaScript:** Seven Set methods, live collection iteration, and Map insertion
  methods add 89 original Test262 passes. Another 539 previously working
  originals passed the expanded required-mode verifier, including the separately
  bounded original data-descriptor helper cohort.
  [Test262 evidence](../zig-browser-compliance-v5/standards/goal-js63/release-js-progress.json).
* **HTML:** Fixed literal NUL in HTML data and foreign-content states while
  preserving character-reference and raw-text behavior. Added 23 actual fixes
  and 24 previously unmeasured inert plaintext projections. Active contexts
  remained denied.
  [HTML evidence](../zig-browser-compliance-v5/standards/goal-html63/release-html-plaintext.json).

Pinned Chromium Headless Shell `158.0.8127.107`, WPT
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`, Test262
`169bb1606b2fa39589677883e833eb5ebf210cd9`. Integrated renderer SHA-256
`1f7bd1e77f75a30f4d1e1d6438aa1596e918656afe16608eb4934d6238bb1041`.

[Visual gut check on the same ten public sites](../visuals/checkpoint-63/README.md).
