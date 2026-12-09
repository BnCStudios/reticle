#!/usr/bin/env bash
# Diagnostics, post-seal. Never treat an incomparable typography profile as an old fail.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 4 ]] || { echo "usage: $0 ARCHIVED_V59 BASELINE_RENDERER UNABRIDGED_V59_WIDE V60_PROOF_DIR" >&2; exit 2; }
A="$1"; B="$2"; W="$3"; O="$4"
args=()
for f in "$O"/baseline/*.json.gz; do [[ ! -s "$f" ]] || args+=(--baseline-preflight "$f"); done
for lane in symbols-fallback empty-clear capped-parent text-overflow adjacent-height fractional-height; do
  args+=(--candidate "$lane" "$O/targeted/$lane.json.gz")
done
if [[ -s "$O/wide-final.json.gz" ]]; then args+=(--candidate wide "$O/wide-final.json.gz"); fi
python "$D/attribute-gains.py" --sealed "$O/release-css-progress.json" \
    --baseline-ledger "$A/release-css-progress.json" --baseline-renderer "$B" --baseline "$W" \
    --baseline-compact "$A/wide-final.json.gz" "${args[@]}" --output "$O/render-attribution.json.gz"
