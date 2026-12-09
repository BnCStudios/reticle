#!/usr/bin/env bash
# Bounded original stock screening plus exact Chromium relations on the same immutable binary.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 5 ]] || { echo "usage: $0 WORKSPACE RELEASE CATALOG FINAL OUT_DIR" >&2; exit 2; }
W="$1"; R="$2"; C="$3"; B="$4"; O="$5"
P="$R/zig-browser-compliance-v5/standards/goal-css59/release-css-progress.json"
mkdir -p "$O"
S=(python "$D/static-census.py" --workspace "$W" --release "$R" --prior "$P" --catalog "$C" --native "$B" --include-plain --font-plain --jobs 2)
"${S[@]}" --preflight-only --output "$O/wide-preflight.json.gz" >"$O/wide-preflight.log" 2>&1
"${S[@]}" --batch --preflight-report "$O/wide-preflight.json.gz" --output "$O/wide-final-full.json.gz" >"$O/wide-final.log" 2>&1
python "$D/compact-evidence.py" "$O/wide-final-full.json.gz" "$O/wide-final.json.gz"
