# Checkpoint 59: larger CSS coverage with exact source-bound font and layout proofs

**2,190 / 40,514 original pinned CSS WPT variants (5.41%)**, up **138** from checkpoint 58.
All **2,052** historical original IDs still pass. Of this checkpoint's additions,
**at least 10** were separately observed passing on the rebuilt v58
renderer under the same profile and are now measured coverage, not engine fixes.

## Shipped

- A measured signed leading margin strut retains both positive and negative
  extrema through an eligible wrapper, and merges at the appropriate
  outer flow boundary. Limited normal-flow, float and flow-root behavior uses
  the actual border boxes and clearance geometry. Deeper float/table/fragment
  combinations remain separate.
- Statically known negative box-length declarations are invalid, including
  their shorthand reset and importance behavior. Valid earlier declarations
  survive. Deferred math, inherited values, or unknown syntax are not
  silently treated as proven invalid.
- Preserved whitespace and measured line wrapping handle bounded pre-line,
  break-spaces and pre-wrap hanging whitespace. Twelve owned dual-engine RGB
  controls and actual native line contribution tests are not WPT score credit.
- Color paint admits invisible text and transparent border endpoints without
  throwing away authored RGB in currentColor or changing hit geometry. Partial
  text/border alpha and group-compositing differences still refuse.
- Exact optional Noto Sans Math fallback reaches the measured punctuation
  outlines. A separate canonical Ahem path maps an available precomposed glyph
  to the **unchanged decomposed UTF-8 input range**. No general shaping, bidi,
  downloaded or redistributable bundled fonts. See the pin and OFL files,
  and retain the v58 Unicode Data Files notice for the generated canonical table.
- Specified/computed CSSOM verifies gradient positions, image values, hints,
  conic angle percentages, typed math, logical emphasis forms and other
  measured declaration cases. These are not gradient paint, HDR paint,
  layout or animation claims.

## Verification and boundaries

[Exact sealed CSS ledger](../zig-browser-compliance-v5/standards/goal-css59/release-css-progress.json) and
[coverage breakdown](../zig-browser-compliance-v5/standards/goal-css59/coverage-summary.json).
New credit includes **17** complete native/Chromium CSSOM fixtures with 235
original subtests, and **121** original rendering relationships
after deduplication. CSSOM is not paint credit. Historical replay covered
**1,306** original rendered relationships, **745** typed CSSOM variants,
and the stock physical-units harness (seven assertions). ReleaseSafe:
**151 cascade, 130 intake, 55 layout**; AArch64 freestanding intake compiled.
Authored controls, unsupported preflight, unrun originals and reference
disagreements are not counted. Eight rectangle-only float variants have a
separate exact original geometry-only/no-font-demand proof, not a global
exception to Ahem asset admission.

Pinned WPT `87fa1c988337be8a0629c8f78d7a89c8d29d8c32`.
Chromium Headless Shell `158.0.8127.107`.
Renderer SHA-256 `80ea3e250d246575c0b20f44995a4a1591b1175022ef4453e57ea66dcab68bd9`.
No new native runtime dependencies.

Unchanged: **1,326 / 1,973 (67.21%)** pinned HTML tree-construction records,
**5,384 / 53,832 (10.00%)** pinned Test262 language files. These are separate
from general site rendering, Web API parity and complete suite execution.
