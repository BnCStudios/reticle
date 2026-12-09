#!/usr/bin/env bash
# Bind the exact final renderer and every retained/new proof into the next ledger.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 4 ]] || { echo "usage: $0 WORKSPACE RELEASE FINAL OUT_DIR" >&2; exit 2; }
W="$1"; R="$2"; B="$3"; O="$4"
S="$R/zig-browser-compliance-v5/standards"
P="$S/goal-css59/release-css-progress.json"
T="$O/targeted"; H="$O/special"; V="$O/cssom"
python "$D/combine-retention.py" --archive "$S/goal-css59" --renderer "$B" \
  --standard "$O/render-standard.json.gz" --rect "$H/rect-only-proof.json.gz" \
  --math "$H/math-fallback.json.gz" --canonical "$H/canonical-ahem.json" \
  --output "$O/render-retention.json.gz"
args=()
for lane in empty-clear capped-parent text-overflow adjacent-height fractional-height; do
  args+=(--render "$lane" "$T/$lane.json.gz")
done
if [[ -s "$O/wide-final.json.gz" ]]; then
  args+=(--render wide "$O/wide-final.json.gz")
  if [[ -s "$O/wide-screened-provenance.json" ]]; then
    args+=(--wide-selector "$O/wide-screened-provenance.json" "$O/wide-screened-ids.txt")
  fi
fi
python "$D/seal-css-progress.py" --workspace "$W" --release "$R" --renderer "$B" \
  --specified "$V/specified" --computed "$V/computed" --color "$V/color" --physical-probe "$O/physical-probe" \
  --previous-ledger "$P" --render-retention "$O/render-retention.json.gz" --cssom-retention "$V/retention.json.gz" \
  --physical-retention "$O/physical-retention.json" --output "$O/release-css-progress.json" \
  --historical-special "$H/rect-only-proof.json.gz" "$H/math-fallback.json.gz" "$H/canonical-ahem.json" \
  --symbols-reftests "$T/symbols-fallback.json.gz" "${args[@]}" \
  --cssom specified-v60 specified "$V/specified-filters.json.gz" \
  --cssom computed-v60 computed "$V/computed-filters.json.gz"
