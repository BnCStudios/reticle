#!/bin/bash
set -euo pipefail
g=/tmp/browser94-regates
out="$g/${1:?result label}"
mkdir -p "$out"
root=/workspace/scratch/cda3e080d9cb
p=/tmp/browser94-recovered-base/zig-browser-compliance-v5/standards
e="$p/site-first-frame-v93"
w="$root/wpt-css-corpus-v12/wpt-87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
ch="$root/chromium-reference-local/browsers/chrome-headless-shell/linux-158.0.8127.107/chrome-headless-shell-linux64/chrome-headless-shell"
b="$g/base-renderer"; c="$g/${2:-candidate-renderer}"
cd "$root"
for f in "$b" "$c"; do for i in $(seq 1 140); do test -x "$f" && break;sleep 1;done;test -x "$f";done
python3 "$e/dash-trusted.py" --archive "$root/dashboard-static-v24" --chromium "$ch" --baseline "$b" --renderer "$c" --font-regular /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf --font-bold /usr/share/fonts/truetype/noto/NotoSans-Bold.ttf --output "$out/dashboard.json" >"$out/dash-test.log" 2>&1 & 
a=$!
python3 "$e/paired-font-site.py" --renderer "$c" --original "$root/site-comparison-v17/working-inputs/mozilla.html" --css-index "$p/site-gate-v81/asset-manifest.json" --css-assets "$g/bodies" --font-index "$p/site-font-v88/wave2/font-list.json" --sfnt-index "$p/site-font-v88/wave2/sfnt-list.json" --font-assets "$g/fonts" --pair "$p/site-gate-v82/dashboard-pair.py" --chromium "$ch" --harness "$root/site-comparison-v23/replay.py" --output "$out/font-site" >"$out/font-site.log" 2>&1 &
i=$!
python3 "$p/site-replay-v92/replay.py" --workspace "$root" --manifest "$p/site-gate-v81/asset-manifest.json" --assets "$g/bodies" --renderer "$c" --chromium "$ch" --dashboard-tool "$p/site-gate-v82/dashboard-pair.py" --out "$out/frames" >"$out/ten.json" 2>"$out/ten.log" &
j=$!
python3 "$p/move37-container-v79/diff-optout.py" --ledger "$p/goal-css77/render-retention.json.gz" --wpt "$w" --baseline "$b" --candidate "$c" --output "$out/retention.json" >"$out/retention.log" 2>&1 &
k=$!
err=0
for pid in "$a" "$i" "$j" "$k"; do wait "$pid" || err=1; done
if ((err)); then tail -n 7 "$out"/{dash-test,font-site,ten,retention}.log; exit 1;fi
python3 "$e/visual-gate.py" --receipt "$out/ten.json" --frames "$out/frames" --font-supplement "$out/font-site/report.json" --out "$out/visual.json"
cat "$out"/{dash-test,font-site,retention}.log
