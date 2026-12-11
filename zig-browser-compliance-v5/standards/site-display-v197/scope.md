# Parse supported outer/inner CSS display aliases

Map `flow` and supported two-keyword flow, flow-root, flex and grid
combinations to their existing typed modes, in either order. Preserve
strict refusal for unsupported and malformed roles rather than granting
new layout capabilities. No CSSOM serializer or archive changes.

Production parse and compute agree with pinned Chromium on the 17 selected
operations from the unchanged display-valid fixture at WPT revision
87fa1c988337be8a0629c8f78d7a89c8d29d8c32. All 55 operations from the unchanged
invalid fixture are refused. Actual supported block snapshot output is
identical for `block flow`, `flow`, and legacy `block`. The scoped inline
fixture still refuses for both alias and legacy path. No whole-file WPT
credit or native-site count change.
