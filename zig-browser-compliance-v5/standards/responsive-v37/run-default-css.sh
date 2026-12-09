#!/usr/bin/env bash
set -euo pipefail
R=$PWD
D="$R/zig-browser-compliance-v5/standards"
W="$R/chromium-reference-local/wpt-official-v7/source"
S=$(echo "$R"/wpt-css-corpus-v12/wpt-*)
O="$R/wide-conformance-v37"
B=$(realpath "$1")
python -B "$D/replay_css_references_v23.py" --all-native --reports "$D/wide_css_report_v23.json" \
 "$D"/css-expanded-v{18,19,20,21,22,23}/*.json \
 "$R/wide-conformance-v32/reference-shards/css-22-of-32.json" \
 "$R"/wide-conformance-v33/reference-shards/css-{23,24}-of-32.json \
 "$R"/wide-conformance-v34/reference-shards/css-{25,26}-of-32.json \
 "$R"/wide-conformance-v35/reference-shards/css-{27,28,29,30,31}-of-32.json \
 --source "$S" --git-tree "$W" --inventory "$R/wide-conformance-v16/css-inventory-v15.json" \
 --zig "$B" --svg-rasterizer /usr/bin/inkscape --jobs 8 --output "$O/default-css.json"
python -B "$D/decoration-v36/compare_default.py" --previous-default "$R/wide-conformance-v36/default-css.json" \
 --current "$O/default-css.json" --output "$O/default-css-delta.json"
