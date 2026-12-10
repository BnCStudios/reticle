# Checkpoint 87: Grid, text, linked CSS, and the Dashboard layout frontier

The baseline is checkpoint 86 (`53045105ea6a92ef06f376838904203878931007`). Production remains pure Zig. The final evaluation uses the same pinned CSS WPT revision and Chromium Headless Shell 158.0.8127.107.

| Scope | Verified / full inventory | Coverage | Net change |
|---|---:|---:|---:|
| CSS WPT variants | 2,672 / 40,514 | **6.60%** | **+80** |
| Test262 originals | 8,354 / 53,832 | 15.52% | Unchanged, not rescored |
| HTML tree records | 1,950 / 1,973 | 98.83% | Unchanged, not rescored |

The **10% CSS target is 4,052**, leaving 1,380 verified passes. The original site goal is **0/10**: no nonblank original-site frame was emitted.

## What the new tests prove

- **25 native CSSOM originals**: identifier escaping, selector serialization, live MediaList mutations, declaration order/priority and shorthand, keyframe offsets and transactional rule-list storage. All groups were checked on the unchanged Chromium fixtures; each assertion maps to the native adapter. This does not claim page JavaScript bindings. [Probe and evidence](../zig-browser-compliance-v5/standards/goal-css87/token-operations/README.md)
- **21 Grid originals**: implicit tracks, row and column placement, bounded auto-fill, intrinsic fixed tracks, percentage children, content alignment, and proved visible overflow. Two waves surveyed the 1,055 remaining original Grid variants in the bounded static roster. [Final wave](../zig-browser-compliance-v5/standards/grid-wave2-v87/README.md)
- **22 text originals**: last-line alignment, word-space justification, a transparent block's real multicolumn line continuations, and RTL placement with a proved strong L run. This is not general bidi. [Text evidence](../zig-browser-compliance-v5/standards/rtl-text-v87/STRONG_L_IN_RTL.md)
- **6 linked CSS originals**: recover optional HTML tags while preserving the actual linked stylesheet and cascade. This is a new same-origin allowlisted capture mode; routes are canonicalized before authorization, and MIME, integrity, origin and bounds remain checked. The 97 eligible original pairs were rechecked; these six satisfy the original exact equality in both engines, not per-pixel cross-engine font equality. Four authored positive controls do match Chromium pixels exactly. [Replay sources](../zig-browser-compliance-v5/standards/linked-reftests-v87/)
- **5 color and 1 clipping original**: color-scheme-dependent `light-dark()`, modern HSL behavior, two independently verified original XYZ cases, and one existing no-clipping reftest measured on the final build. The original XYZ fuzzy metadata is retained. [Combined ledger](../zig-browser-compliance-v5/standards/goal-css87/release-css-all-v87.json)

The broader intermediate scan checked all 11,349 uncredited cases in the bounded safe static roster; 76 admitted both sides. The final engine rechecked the union of those admissions and the 21 Grid cases (88 unique originals). Exclusions, simple compile admissions, blank outcomes and authored controls never increase the numerator. All 2,067 pinned default-profile captures were byte-identical to v86.

## Original-site regressions

The exact offline [desktop Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) advanced from normalized rule **1045** to **past stylesheet admission**, with 172 admitted and 2,053 safely proved absent. The native build now handles bounded empty clips without discarding DOM identity, viewport-fixed boxes, signed inset bands, local SVG symbols, and an arena-backed aggregate cascade. Final proof includes 34 authored positioning/clip/paint frames, 30 SVG comparisons (18 actual archived symbol definitions in controlled hosts), and 9 DPR-one border measurements.

The archive still fails in **layout**, at the generated caret's fractional margin and its fixed flex sizing, before a complete frame exists. The separate 390 px run remains at rule 691. Eleven other historical stylesheet bodies were restored byte-for-byte for four original URLs. The first real blockers there include visible web fonts and unresolved container queries. The detached font and fixed-row proofs are not browser renders. None of the original ten earned a screenshot. [Archive replay](../zig-browser-compliance-v5/standards/site-assets-v87/archived-final.json)

Run the linked stylesheet roster through `zig build test-linked-reftests` in this profile, passing the exact local WPT tree/checkout, pinned Chromium, and candidate binary. The [integrated verification receipt](verification-v87.json) binds final source evidence and the supported scopes.
