#!/usr/bin/env bash
set -euo pipefail
[[ $# = 5 || $# = 6 ]] || { echo "usage: $0 WORKSPACE EXACT_V64 CANDIDATE CANDIDATE_RENDERER OUT [WORKERS]" >&2; exit 2; }
D="$(cd "$(dirname "$0")" && pwd)"
W="$(realpath "$1")"; BASE="$(realpath "$2")"; SRC="$(realpath "$3")"; BIN="$(realpath "$4")"; O="$(realpath -m "$5")"; J="${6:-1}"
S="$BASE/zig-browser-compliance-v5/standards"; PRE="$S/goal-css64/release-css-progress.json"
WPT="$W/wpt-css-corpus-v12/wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
GIT="$W/chromium-reference-local/wpt-official-v7/source"
INV="$W/wide-conformance-v16/css-inventory-v15.json"
mkdir -p "$O" "$O/probes"
export TMPDIR="$O"
export PYTHONPYCACHEPREFIX="$O/pycache"
export CSSOM_STANDARDS_ROOT="$S" V60_FILTER_PROOF_ROOT="$S/goal-css60"
cd "$W"
printf '%s  %s\n' cf995aa75b62611ffacd2dd6498955c6e3a375123b7a58525eaaceb7a356a6d7 "$PRE" | sha256sum -c
bash "$D/build-cssom.sh" "$W" "$SRC" "$O/probes" >"$O/probes-build.log" 2>&1
ZIG_LOCAL_CACHE_DIR="$O/probes/cache" bash "$W/wide-conformance-v53/absolute-units/build-probe.sh"   "$SRC" "$O/probes/physical" >>"$O/probes-build.log" 2>&1
if [[ "$BASE" == "$SRC" ]]; then
    PHYSICAL_BASE="$O/probes/physical"
else
    PHYSICAL_BASE="$O/probes/predecessor-physical"
    ZIG_LOCAL_CACHE_DIR="$O/probes/cache" bash "$W/wide-conformance-v53/absolute-units/build-probe.sh"       "$BASE" "$PHYSICAL_BASE" >>"$O/probes-build.log" 2>&1
fi
python "$D/retain-render-v64.py" --workspace "$W" --release "$BASE" --native "$BIN" --batch --jobs "$J"   --v57-ledger "$S/goal-css57/release-css-progress.json" --v57-wide "$S/goal-css57/wide-final.json.gz"   --output "$O/render-standard.json.gz" >"$O/render-standard.log" 2>&1
CAT=${RETENTION_CATALOG:-"$O/static-catalog.json"}
if [[ -v RETENTION_CATALOG ]]; then
    CAT="$(realpath "$CAT")"
    printf '%s  %s\n' 5dc253a7c5ede63ef7a5ba78dd38d1382632dfba7209f76cd2b101d4068a71da "$CAT" | sha256sum -c
else
    python "$D/static-census.py" --workspace "$W" --release "$BASE" --output "$CAT" >"$O/catalog.log" 2>&1
fi
bash "$D/run-historical-special.sh" "$W" "$BASE" "$CAT" "$BIN" "$O/special" >"$O/special.log" 2>&1
python "$S/goal-css60/replay-symbols2.py" --workspace "$W" --helper "$S/goal-css56/original-census.py"   --native "$BIN" --font /usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf   --prior "$S/goal-css59/release-css-progress.json" --output "$O/special/symbols-fallback.json.gz" >"$O/special/symbols-fallback.log" 2>&1
python "$D/combine-retention-v64.py" --archive "$S/goal-css64" --standard "$O/render-standard.json.gz" --renderer "$BIN"   --rect "$O/special/rect-only-proof.json.gz" --math "$O/special/math-fallback.json.gz"   --canonical "$O/special/canonical-ahem.json" --symbols "$O/special/symbols-fallback.json.gz"   --output "$O/render-retention.json.gz"
python "$D/retain-cssom-v63.py" --source "$WPT" --wpt-git "$GIT" --inventory "$INV" --workers "$J"   --specified "$O/probes/specified" --computed "$O/probes/computed" --color "$O/probes/color"   --output "$O/cssom-retention.json.gz" >"$O/cssom.log" 2>&1
python "$W/wide-conformance-v53/absolute-units/exact-physical-harness.py"   --candidate "$O/probes/physical" --baseline "$PHYSICAL_BASE" --output "$O/physical-retention.json" >"$O/physical.log" 2>&1
python "$D/verify-retention-v64.py" --ledger "$PRE" --render "$O/render-retention.json.gz"   --cssom "$O/cssom-retention.json.gz" --physical "$O/physical-retention.json" --renderer "$BIN"   --specified "$O/probes/specified" --computed "$O/probes/computed" --color "$O/probes/color"   --physical-probe "$O/probes/physical" --output "$O/verified-retention.json"
