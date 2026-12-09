# CSS variable parity: exact WPT category and local semantic controls

This is a category baseline, not a browser-wide parity number. The
upstream manifest lists 183 css-variables reftests, 65 testharness cases
and 4 crash tests at the pinned WPT revision, plus 29 support paths.
The existing static, script-free adapter qualifies **128 exact pairs**
across the entire category. The other 55 reftest variants and other
test types are not runs.

The two checkpoint-13 measured failures were feature-query cases, not
direct variable substitution: `variable-supports-09.html` checks valid
`var(--a)` while rejecting an invalid fallback token, and
`variable-supports-60.html` checks that `--0` is a valid name. Because
a positive feature query alone can mask nonexistent runtime behavior,
the six local controls separately exercise:

1. A cycle in a fallback that is never evaluated.
2. A real self-cycle and fallback at the consuming declaration.
3. Computing parent values before inheritance.
4. Invalid-at-computed-value time without reviving an earlier declaration.
5. Case-sensitive custom-property names.
6. Cascade priority before variable resolution.

The actual pinned Chromium result of each local control is green; the
Zig runner compares its produced raster against its own explicit green
control. These six controls are not upstream WPT tests. For the subtle
case, the [CSSWG editor draft](https://drafts.csswg.org/css-variables/#using-variables)
defines fallback substitution conditional on guaranteed-invalid results,
and the [pinned WPT cycle case](https://github.com/web-platform-tests/wpt/blob/87fa1c988337be8a0629c8f78d7a89c8d29d8c32/css/css-variables/variable-cycles.html#L412-L423)
locates the unused-branch rule. The script-bearing upstream file is not
part of static rendering.

Use `standards/css_variable_comparison_v14.py` in the compliance
directory. Pass the pinned source/Git tree, Chromium and rasterizer
from [UPSTREAM_V12.md](UPSTREAM_V12.md), the checkpoint-13 CSS report
to recover the exact two URLs, and optionally the inventory JSON
produced by `test-upstream` (`--category-inventory`) for all 128 pairs.
The test runner requires exact Git blob content and applies the same
static rendering checks as the broad runner. It preserves separate
expected, inconclusive, unsupported, and mismatched evidence.

## Measured result

Replaying the same 128 eligible pairs on the new and previous binaries
used byte-identical fixture blobs and repeated the Chromium outcomes
and raster hashes. Chromium passed all 128 in this custom adapter.
Zig went from **0 to 50 passes**; the new remainder is 15 measurable
differences and 63 unsupported pairs. Both previously failing pinned
feature queries now match. All six authored runtime controls render the
expected green in Chromium and compare equal to Zig's independent
green reference. These results overlap the main CSS shard where the
same tests occur; do not add the two gain counts.
