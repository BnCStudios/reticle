#!/usr/bin/env bash
set -euo pipefail
(( $# >= 5 )) || { echo "usage: $0 WORKSPACE EXACT_V63 RENDERER RETENTION_DIR SEAL_OUT [--render lane proof ...] [--cssom lane kind proof ...]" >&2; exit 2; }
D="$(cd "$(dirname "$0")" && pwd)"
W="$1"; R="$2"; B="$3"; O="$4"; P="$5"; shift 5
[[ -s "$O/verified-retention.json" ]] || { echo "Full 2,428-row aggregate gate required" >&2; exit 3; }
python "$D/seal-v64-candidate.py" --workspace "$W" --release "$R" --renderer "$B" \
 --specified "$O/probes/specified" --computed "$O/probes/computed" --color "$O/probes/color" \
 --physical-probe "$O/probes/physical" \
 --previous-ledger "$R/zig-browser-compliance-v5/standards/goal-css63/release-css-progress.json" \
 --render-retention "$O/render-retention.json.gz" --cssom-retention "$O/cssom-retention.json.gz" \
 --physical-retention "$O/physical-retention.json" \
 --historical-special "$O/special/rect-only-proof.json.gz" "$O/special/math-fallback.json.gz" \
 "$O/special/canonical-ahem.json" "$O/special/symbols-fallback.json.gz" --output "$P" "$@"
