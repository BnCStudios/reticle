# Checkpoint 92: Symbols, aspect ratios, and flex-item descendants

| Pinned profile | Verified / full inventory | Coverage | New |
|---|---:|---:|---:|
| CSS WPT variants | 2,818 / 40,514 | 6.96% | +34 |
| JavaScript Test262 originals | 8,673 / 53,832 | 16.11% | +271 |
| HTML tree construction | 1,952 / 1,973 | 98.94% | 0 |
| Original archived sites with a nonblank native frame | 0 / 10 | 0% | 0 |

- **JavaScript:** the Zig VM now tracks native Symbol identity, the registry, symbol-keyed properties, and reflection. All 271 additional whole Test262 originals matched pinned Chromium in 530 required modes. All 16,663 earlier raw diagnostic outcomes were unchanged. [Proof](../zig-browser-compliance-v5/standards/goal-js92/)
- **CSS:** 13 ordinary and nine positioned aspect-ratio reftests newly render to their references. The native CSS API adapters verify one whole offset shorthand fixture and 11 whole Typed OM numeric variants against Chromium. This is not a page-JavaScript WebIDL binding or a CSS paint claim for those 12 variants. [Proof](../zig-browser-compliance-v5/standards/goal-css92/)
- **HTML:** stable parser-time node handles, separate live attributes and formatting tokens, and correct foster insertion after tree mutations. Native callback replays match the four outstanding Chromium component trees, but the original JavaScript has not run natively; none are scored. All 1,952 previous HTML outputs are unchanged. [Proof](../zig-browser-compliance-v5/standards/goal-html92/)
- **Rendering:** flex rows now measure the supported ordinary block and inline descendants at their actual width. The unchanged [Bootstrap Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/) clears the offcanvas wrapper and stops at the live nested column with auto overflow. The same ten original captures were replayed; six have their exact linked stylesheet sets. A flat scripts-off paint is not a nonblank site frame or a screenshot claim. All 2,067 prior default-profile render outputs are byte-identical. [Layout](../zig-browser-compliance-v5/standards/layout-v92/) · [Site replay](../zig-browser-compliance-v5/standards/site-replay-v92/)

[Integrated verification](verification-v92.json). These pinned coverage metrics are not full browser compliance.
