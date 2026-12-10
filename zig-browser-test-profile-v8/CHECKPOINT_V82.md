# Checkpoint 82: fractional widths through native rendering

Baseline: Git checkpoint 81 at `0e11eba7ed92a271e851fce29722d487fe866c85`. Native renderer verified below: SHA-256 `51e5f52adc7f840186c0342c973559e3f8f617d13f5d65fad1751b79ee619beb`. Same pinned upstream inventories and Chromium Headless Shell 158.0.8127.107, no runtime dependency additions.

| Pinned suite | Verified original tests / inventory | Inventory coverage | New credit |
|---|---:|---:|---|
| CSS WPT variants | 2,500 / 40,514 | 6.17% | 4 from physical inset CSSOM support; 6 newly measured existing behavior |
| JavaScript Test262 standalone originals | 7,131 / 53,832 | 13.25% | 5 from comma-expression and own-property changes, passing both required modes |
| HTML tree-construction fixture records | 1,950 / 1,973 | 98.83% | 9 newly measured inert parser cases |

Counting is cumulative, based on unchanged upstream identities. It is not a pass rate for an actively executed full suite; excluded and uncredited tests are not passes. HTML's last 23 records comprise 17 Chromium/upstream differences and six execution-dependent originals. HTML-tree coverage is not general HTML compliance. CSSOM passes below do not demonstrate rendering parity.

## Verified changes and visible evidence

- [Fractional width](../zig-browser-compliance-v5/standards/fractional-width-v82/README.md): native used widths remain on a 1/64 CSS-pixel grid through the supported definite block and fixed-flex layout path. Shared paint and interaction edges are projected consistently. Eight authored full RGB comparisons pass against pinned Chromium, while the predecessor and the opt-out profile refuse the same inputs. The layout suite passed 61 tests.
- [All ten archived pages](../zig-browser-compliance-v5/standards/site-gate-v82/README.md): the unchanged top-level archive gate still returns ten `UnsupportedExternalStylesheet` refusals. No new Zig screenshots. In the separate three-route replay of https://getbootstrap.com/docs/5.3/examples/dashboard/, the stylesheet moved from active rule 258 to rule 339 (43 to 46 admitted rules). The next active declaration is the inset `box-shadow` that paints the visible table stripes, confirmed in 40 original cells by stock Chromium. The new render is not yet available.
- [Move 37](../zig-browser-compliance-v5/standards/move37-fractional-v82/README.md): the detached dependency worklist used the fractional **content** box, not frame or border-box width. Eight native frames match Chromium RGB; interior hits agree. Each size edit evaluates one of two dependencies, a no-op zero, and a 1/64-pixel mismatch preserves prior published state. Not a production container-query integration.
- [CSSOM](../zig-browser-compliance-v5/standards/goal-css82/CSSOM_V82.md), [Test262](../zig-browser-compliance-v5/standards/goal-js82/README.md), and [HTML tree](../zig-browser-compliance-v5/standards/goal-html82/README.md) contain original-case evidence and exact limits.

## Integrated verification

The [release verification receipt](verification-v82.json) identifies the exact renderer, the ten exact new CSSOM results rechecked with native adapters built from the merged source, and byte-identical common-profile outcomes on 2,067 pinned WPT inputs (1,852 admissions and 215 refusals). All 14 prior authored production container RGB comparisons still pass. Native CSS intake passed 194/194. Seven legacy standalone CLI assertions omit opaque alpha; the old and new binaries return the same failures byte-for-byte after removing elapsed time. These regression checks are not a rescore of the historical eligibility profiles.
