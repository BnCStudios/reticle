#!/usr/bin/env bash
# Independently reattest historical stock typography and exact no-font roles.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 5 ]] || { echo "usage: $0 WORKSPACE RELEASE CATALOG FINAL OUT_DIR" >&2; exit 2; }
W="$1"; R="$2"; C="$3"; B="$4"; O="$5"
S="$R/zig-browser-compliance-v5/standards"
# Historical selection deliberately predates the first credit for these IDs.
P="$S/goal-css58/release-css-progress.json"
mkdir -p "$O"
python "$D/static-census.py" --workspace "$W" --release "$R" --catalog "$C" --native "$B" --prior "$P" \
  --include-plain --font-plain --batch --jobs 1 --ids-file "$D/rect-only-ids.txt" \
  --output "$O/rect-only-raw.json.gz" >"$O/rect-only.log" 2>&1
python "$D/rect-only-check.py" --workspace "$W" --release "$R" --native "$B" \
  --report "$O/rect-only-raw.json.gz" --output "$O/rect-only-proof.json.gz" >>"$O/rect-only.log" 2>&1
python "$D/replay-math-retention.py" --workspace "$W" --helper "$S/goal-css56/original-census.py" --native "$B" \
  --font /usr/share/fonts/truetype/noto/NotoSansMath-Regular.ttf --prior "$P" \
  --output "$O/math-fallback.json.gz" >"$O/math-fallback.log" 2>&1
python "$S/goal-css59/replay-ahem-canonical.py" --workspace "$W" --helper "$D/static-census.py" \
  --native "$B" --output "$O/canonical-ahem.json" >"$O/canonical-ahem.log" 2>&1
