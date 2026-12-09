#!/usr/bin/env bash
# Build the exact stock geometry adapter on base and candidate, then run
# Chromium + all seven native observations from the original test document.
set -euo pipefail
if [ "$#" -ne 5 ]; then echo "usage: $0 WORKSPACE BASE CANDIDATE BUILD_DIR REPORT" >&2; exit 1; fi
workspace="$(realpath "$1")"; base="$(realpath "$2")"; candidate="$(realpath "$3")"
dir="$(realpath -m "$4")"; report="$(realpath -m "$5")"; mkdir -p "$dir"
cd "$workspace"
tool=zig-browser-compliance-v5/standards/goal-css53
cmp "$tool/exact-physical-harness.py" "$base/$tool/exact-physical-harness.py"
cmp "$tool/../goal-css47/cssom-exact.py" "$base/$tool/../goal-css47/cssom-exact.py"
bash "$base/$tool/build-probe.sh" "$base" "$dir/physical-base"
bash "$base/$tool/build-probe.sh" "$candidate" "$dir/physical-final"
python "$tool/exact-physical-harness.py" --baseline "$dir/physical-base" --candidate "$dir/physical-final" --output "$report"
