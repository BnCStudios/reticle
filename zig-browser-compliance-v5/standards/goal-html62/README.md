# Pinned inert HTML tree census: HTML image alias and expanded measurement

The HTML in-body builder now treats a start tag named `image` as void HTML
`img` after the foreign-content decision. Authored byte spans and attributes
remain those of the original token. SVG `image` is unchanged. Authored unit
controls cover case-insensitive spelling, attribute retention, HTML foreign
integration, void sibling shape, table fostering and fragment insertion. See
[WHATWG in-body tree construction](https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inbody).

The test input remains the original pinned WPT HTML tree corpus: 62 Git-verified
`.dat` files, 1,973 original records at
`87fa1c988337be8a0629c8f78d7a89c8d29d8c32`. All 1,326 previously credited
identities were rerun under their original three adapters, preserving the exact
ID/source-hash set. A fourth deny-by-default detached comparator gives separately
auditable document and fragment observations. It compares full element/text
projection, attributes, namespaces, and parentage; document projections also
include comments, processing instructions and nested template contents.
Fragments in the expanded cohort cover only element/text and attributes.
9 historical IDs unique to the earlier adapter scopes remain credited by their
fresh reruns rather than by dissimilar output modes.

The merged score is **1,763 / 1,973 (89.36%)**, up 437: **435 newly measured
already-passing** and **2 actual parser fixes** (`tests1.dat:0090`,
`tests19.dat:0093`). No prior loss. The expanded adapter compares 1,766
unchanged originals: 1,754 agree among Chromium, Zig and upstream after the fix
versus 1,752 on the prior code. It excludes 207 originals (117 scripted or
explicitly unsafe; 87 rejected by resource/tag admission; two unsupported
fragment contexts; one unsupported upstream tree projection), and credit
excludes 12 Chromium/upstream disagreements on the expanded profile. This is
not all-node parsing, parse errors, scripting, HTML APIs, or overall browser
parity. ReleaseSafe parser/module controls: 47/47.

For this lane, the exact candidate is the shipped parser module, not an
alternate parser. The CLI normal fragment probe and matched document diagnostic
compile that same module. The candidate parser Git blob is
`ec44621de7daf95454fff64bb730a7f5bcecca5b` (v61:
`229fac979604597cb3a2a2c99476082241502589`). Release evidence binds all four
baseline/candidate executable SHA-256 values, pinned Chromium Headless Shell
158.0.8127.107, per-record input SHA-256, and per-file Git blob and SHA-256.

To reproduce, use Zig 0.17.1 and build `main.zig` and
`instruction_oracle_v37.zig` against `dom.zig` for both parent and candidate.
Run `html_census_v62.py --help` in the standards directory for the exact input
arguments. Also replay the previous `wide_html.py`,
`wide_html_fragments_v16.py --allow-reference-splits`,
and `unknown_wpt.py` adapters on the candidate CLIs. Use deterministic
`gzip -n` for JSON reports and pass their resulting bytes to
`seal_html_census.py` to compute the deduplicated release ledger.
