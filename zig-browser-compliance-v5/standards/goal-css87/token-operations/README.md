# Native CSSOM state and token operations

This lane verifies **25** previously unverified pinned originals against
Chromium Headless Shell 158, with **151** full stock harness groups and
**353** projected native checks. The pinned CSS inventory stays **40,514**
variants. This lane carries 25 unique original IDs; no projection row,
unit test, or internally authored fixture counts as a separate WPT pass.
See `exact-v87.json.gz` for original byte hashes, complete Chromium
assertion groups and results, native probe inputs/results, and exclusions.

The new bounded native operations are implemented in pure Zig:

- CSSOM identifier escaping preserves UTF-16 code units, including unpaired
  surrogates; handles null replacement, control escapes and initial digits.
  The standalone API also exercises the arity check, missing argument and
  primitive ToString path. The web runtime must still bind it to DOMString.
- Selector text recognizes CSS identifiers and escapes, namespace bindings,
  attributes, combinators and bounded functional pseudo selectors. It
  canonicalizes An+B and rolls back a rejected selector-list update.
  This is selector **serialization** and does not imply selector matching,
  pseudo-tree construction, or dynamic restyling.
- Ordered declaration blocks handle positive and invalid setters, priority
  replacement versus duplicate CSS text priority, declaration separators,
  physical/logical homogeneous shorthand vectors, case-sensitive custom
  properties, and the CSS-wide `all` shorthand. Serialization requiring
  expansion into an unrepresented registry of every exposed longhand is
  refused.
- MediaList stores ordered media queries, coalesces duplicate appends,
  refuses multiple-query append operations, matches deletion using the
  parsed representation, and removes every duplicate. Bounded query
  features serialize without inventing a viewport; matching and event
  delivery are separate capabilities.
- Keyframe offset lists serialize percentages, ranges and from/to tokens.
  Appending multiple rules or a trailing at-rule does not mutate a roster.
  CSSRule handles survive deletion as detached objects, without corrupting
  the parent associations of retained siblings.

The fixed audited roster and exact helper blob pins are in `replay.py`.
Reviewed original script assertions are projected to the native entry point
without executing them natively. The unmodified originals execute in
sandboxed Chromium with only their exact fixture/helper routes, a strict CSP,
no service worker, and no external requests. No URL is dereferenced by
namespace parsing. No CSSOM case is treated as a paint or page-binding test.

## Reproduce

Set `W` to the workspace with the exact pinned WPT/Chromium/toolchain,
`R` to this checkout, and `OUT` to a scratch output directory.

```sh
mkdir -p "$OUT/cache"
Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
export ZIG_GLOBAL_CACHE_DIR="$OUT/global" PYTHONDONTWRITEBYTECODE=1
"$Z" build-exe -fno-llvm -fno-lld -OReleaseSafe --cache-dir "$OUT/cache" \
  "$R/zig-browser-style/src/cssom_tokens_probe.zig" -femit-bin="$OUT/cssom-state"
S="$R/zig-browser-compliance-v5/standards"
C="$(find "$W/chromium-reference-local" -name chrome-headless-shell -type f | head -1)"
python3 -B "$S/goal-css87/token-operations/replay.py" --standards "$S" \
  --corpus-root "$W" --ledger "$S/goal-css86/release-css-all-v86.json" \
  --native "$OUT/cssom-state" --chromium "$C" --output "$OUT/exact-cssom-state.json.gz"
```
