# v252: Grid CSSOM state and positioned SVG viewport clipping

Grid declaration state now preserves the right cascade priority and serialization order. Four complete unmodified WPT originals pass: three cover newly measured existing behavior, and one exercises a new computed-priority capability. The pinned CSS ledger reaches 3,003/40,514 (7.41%). The original assertions, authored controls, and prior Grid retention are kept separate. This bounded CSSOM path does not claim active Grid rendering or a complete DOM API.

The real native SVG writer now snaps and clips the narrow ordinary positioned SVG viewport case described in svg/README.md. All 24 authored whole-crop comparisons against pinned Chromium match exactly. No production archive substituted data or changed source. The standalone paint gain does not count a whole page.

Full renderer replay still yields 1/10 meaningful originals under the same scripts-off profile, with all 2,067 prior records unchanged. Frozen JS remains 9,917/53,832 (18.42%), and HTML-tree 1,956/1,973 (99.14%).
