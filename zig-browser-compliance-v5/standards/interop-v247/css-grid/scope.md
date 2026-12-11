# Native Grid shorthand declaration transactions

The existing specified Grid grammar now exposes its own typed expansion:
grid-template owns rows, columns and areas; grid additionally owns auto
rows, auto columns and flow. Area rows retain their implied auto size
and coincident named boundaries, and the two auto-flow forms correctly
select their written axis and dense flag. Declarations can be read,
rewritten or removed through genuine longhand slots with scoped reset
and source-order priority. Canonical shorthands project only when the
current component set is representable. No layout, paint, or page
rendering capability is claimed.

Pinned unchanged Chromium/WPT: two whole original files, 91/91
assertions (63 grid, 28 grid-template) across 16 original shorthand
calls, with actual declaration-state reads, remove/re-set round trips
and all owned longhands removed. 13 authored actual CSSOM controls
match. A 245-byte valid specified shorthand stays representable while
its 261-byte expanded longhand safely refuses the bounded state setter
without disturbing previous declarations, matching the acknowledged
capacity scope rather than faking a successful expanded state. No
quota change. ReleaseSafe declaration/spec unit suite 363/363.
Candidate CSS 2,995/40,514 (7.39%).
