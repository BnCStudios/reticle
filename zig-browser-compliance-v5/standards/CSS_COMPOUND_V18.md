# Compound CSS variable substitution

The Zig cascade can now resolve `var()` embedded in bounded declaration
values: multiple references, adjacent references, references inside an RGB
function, and compound fallbacks. Substituted values are retained through
inheritance. This fixes both invalid-at-computed-value semantics (do not
revive a previously losing declaration) and valid composed values such as
`rgb(0, var(--green), 0)`. A numeric token next to a substituted reference
does not become a new dimension, and adjacent identifiers do not silently
merge. See [CSS Variables 1: variable substitution](https://drafts.csswg.org/css-variables-1/#substitute-a-var).

This is a bounded implementation, not a general CSS Syntax parser. Limits
include a 1,024-byte single value, 4,096 bytes of aggregate expanded custom
values per element, and existing recursion and property limits. Full syntax
error recovery, CSS escapes, exact CSSOM custom-property serialization,
transforms and gradient/border rendering remain separate. The test drivers and Chromium are not production dependencies.

- [Authored Chrome and Zig controls](css-compound-vars-controls-v18.json):
  all nine match, covering opaque RGB composition, adjacent reference tokens,
  computed inheritance, fallback, and non-merging boundaries.
- [Frozen WPT CSS variables comparison](css-variable-category-v18.json):
  the same pin, 128 test/reference pairs and browser executable as the
  checkpoint 16 baseline. Compatibility went from **98 to 113 of 128**;
  no regressions or mismatches occurred and 15 cases remain unsupported.
  The native sweep uses the verified frozen Chromium
  outcomes, then freshly runs each recovered pair in both engines. Paired
  comparisons measure within-engine test/reference relationships, not pixel
  equality between different rasterizers.

Use `css_variable_replay_v18.py` with the shipped
`css-variable-category-v16.json` baseline, exact pinned WPT metadata and
checkout, and Chromium 158.0.8127.107. Both evidence drivers require the
ReleaseSafe `zig-styled-browser` and the same test-only SVG rasterizer. The
native audits were built with `-Dcpu=baseline`.
