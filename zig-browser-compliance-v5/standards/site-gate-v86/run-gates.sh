#!/usr/bin/env bash
# Verify the identical historical ten captures and the three separately pinned
# scripts-off lanes without network navigation or substitute asset bodies.
set -euo pipefail
if (($# != 6)); then
    echo "usage: run-gates.sh WORKSPACE BASELINE CANDIDATE CHROMIUM EXACT_THREE_STYLESHEET NEW_REPORT_DIR" >&2
    exit 2
fi
self=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
project=$(realpath -- "$1")
base=$(realpath -- "$2")
candidate=$(realpath -- "$3")
chrome=$(realpath -- "$4")
sheet=$(realpath -- "$5")
out=$6
mkdir -- "$out"
report=$(cd -- "$out" && pwd)
drivers=$self/..
stock=$project/site-comparison-v23/replay.py
dash=$drivers/site-gate-v82/dashboard-pair.py
three=$drivers/site-gate-v83/three-pair.py
mobile=$drivers/site-gate-v84/dashboard-responsive-replay.py
sha256sum "$base" "$candidate" "$chrome" >"$report/input-shas.txt"
python -B "$stock" --verify-only >"$report/pins.json"
python -B "$stock" --zig "$base" --out "$report/original-baseline" --desktop-only
python -B "$stock" --zig "$candidate" --out "$report/original-candidate" --desktop-only
python -B "$drivers/site-gate-v82/compare-top-level.py" "$report/original-baseline/observations.json" "$report/original-candidate/observations.json" >"$report/original-diff.json"
python -B "$dash" --project "$project" --baseline "$base" --candidate "$candidate" --chromium "$chrome" --out "$report/dashboard-1280"
python -B "$mobile" --project "$project" --baseline "$base" --candidate "$candidate" --chromium "$chrome" --dashboard-tool "$dash" --out "$report/dashboard-390"
for lane in baseline candidate; do
    if [[ $lane == baseline ]]; then binary=$base; else binary=$candidate; fi
    python -B "$three" --project "$project" --renderer "$binary" --chromium "$chrome" --dashboard-tool "$dash" --stylesheet "$sheet" --out "$report/three-$lane" >"$report/three-$lane.log"
done
sha256sum --check "$report/input-shas.txt"
