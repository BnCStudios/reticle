# Checkpoint 88: paint, flow, import graphs, and two exact site frontiers

Baseline: checkpoint 87 (`ab8c6eb642cc7c5e5449530f7e1bb98087341d68`). The browser remains pure Zig. Native comparisons use the same frozen upstream sources and Chromium Headless Shell 158.0.8127.107.

| Scope | Verified / full pinned inventory | Coverage | Change |
|---|---:|---:|---:|
| CSS WPT variants | 2,727 / 40,514 | **6.73%** | **+55** |
| Test262 originals | 8,354 / 53,832 | 15.52% | Carried forward; not rescored |
| HTML tree construction | 1,950 / 1,973 | 98.83% | Carried forward; not rescored |
| Exact original sites with meaningful native frames | 0 / 10 | 0% | Unchanged |

The 10% CSS target is 4,052 verified variants; 1,325 remain. No synthetic, incomplete, or blank result is added to the numerator.

- **37 outline and one visibility WPT original:** independent solid and double outline paint with signed offsets, genuine current-color and used border geometry, measured negative contour handling, and hidden content that retains its layout while explicitly visible descendants can paint. Patterned border/outline paint remains unshipped. [Outline](../zig-browser-compliance-v5/standards/outline-paint-v88/) · [Visibility](../zig-browser-compliance-v5/standards/visibility-paint-v88/)
- **8 Grid and 4 column-spanner originals:** real `auto-fit` occupancy and collapsed gutters, signed line placement, bounded intrinsic/fixed-width grids, and measured independent column sets before and after spanners. Earlier WPT cases remain separately accounted for. [Grid](../zig-browser-compliance-v5/standards/grid-autofit-v88/) · [Columns](../zig-browser-compliance-v5/standards/column-spanners-v88/)
- **5 CSSOM original files:** declaration value and priority order, shorthand set/remove, error recovery and mutable keyframe declarations. Native adapter assertions, not page JS bindings. One original stock Chromium fails remains uncredited. [CSSOM evidence](../zig-browser-compliance-v5/standards/goal-css88/cssom-state/)
- **Linked CSS:** the opt-in recovered HTML profile handles authenticated same-origin `@import` closures, relative stylesheet bases, preserved cascade order, and proved media/supports conditions. Eleven authored comparisons match Chromium pixels exactly; six refusal controls publish nothing. No complete original WPT import case was newly verified in the 33 closed pairs screened. The capture-only attribute and bare-type-selector budget controls are five additional exact authored frames and seven atomic refusals, not standards credit. [Evidence](../zig-browser-compliance-v5/standards/css-import-v88/)

## Original site frontiers

- [Desktop Dashboard](https://getbootstrap.com/docs/5.3/examples/dashboard/): the real fixed theme row now reaches anchored fractional layout, with exact measured position, caret, icon, and action in controlled Chromium comparisons. The unchanged page advances to its **actual navbar exterior blur shadow**. That shadow is not approximated. No complete native page frame.
- [www.mozilla.org/en-US/](https://www.mozilla.org/en-US/): exact archived CSS and HTML now clear all ten font-face declarations, the passive unquoted URL, the bounded captured attribute index, and the large bare-type reset selector. Eight authentic host-pinned WOFF2 faces are checked against host-prepared SFNT; two explicit unavailable local faces are separately attested. This is not native WOFF2 decompression, full shaping, or italic paint support. Final native CSS first refusal is rule 37, UnsupportedProperty, at the quote reset. No complete native frame.

All 2,067 prior default snapshot outputs remain byte-identical. See the [integrated receipt](verification-v88.json) and [full CSS ledger](../zig-browser-compliance-v5/standards/goal-css88/release-css-all-v88.json). No screenshot is included because none of the ten original-site replays emitted a nonblank native frame.
