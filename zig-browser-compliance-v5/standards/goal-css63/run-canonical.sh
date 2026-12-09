#!/usr/bin/env bash
set -euo pipefail
P="$(cd "$(dirname "$0")" && pwd)"
W="$1"; ARCHIVE="$2"; PROBES="$3"
S="$ARCHIVE/zig-browser-compliance-v5/standards"
LEDGER="$S/goal-css62/release-css-progress.json"
CH=$(find "$W/chromium-reference-local/browsers" -type f -name chrome-headless-shell|head -1)
O="$P/canonical"; mkdir -p "$O"
sha256sum "$PROBES"/{specified,computed,color} "$LEDGER" > "$O/inputs.sha256"
python "$P/replay.py" --standards "$S" --corpus-root "$W" --ledger "$LEDGER" --specified "$PROBES/specified" --computed "$PROBES/computed" --chromium "$CH" --output "$O" --pick "$P/verified-picks.txt" | tee "$O/replay.log"
python "$P/holdout.py" "$CH" "$PROBES/computed" > "$O/holdout.json"
sha256sum -c "$O/inputs.sha256"
sha256sum "$O"/{specified-candidate.json.gz,computed-candidate.json.gz,holdout.json} > "$O/proofs.sha256"
