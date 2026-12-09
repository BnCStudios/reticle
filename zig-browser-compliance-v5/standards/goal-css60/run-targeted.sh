#!/usr/bin/env bash
# Single bounded worker per lane. Use a completed immutable renderer.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 6 ]] || { echo "usage: $0 WORKSPACE RELEASE CATALOG FINAL OUT_DIR SYMBOLS_RUNNER" >&2; exit 2; }
W="$1"; R="$2"; C="$3"; B="$4"; O="$5"; Y="$6"
S="$R/zig-browser-compliance-v5/standards"
P="$S/goal-css59/release-css-progress.json"
mkdir -p "$O"
for lane in empty-clear capped-parent text-overflow adjacent-height fractional-height; do
  opt=(); [[ $lane = empty-clear ]] || opt=(--font-ahem-bold)
  python "$D/static-census.py" --workspace "$W" --release "$R" --catalog "$C" --native "$B" --prior "$P" \
    --include-plain --font-plain "${opt[@]}" --batch --jobs 1 --ids-file "$D/targeted/$lane.txt" \
    --output "$O/$lane.json.gz" >"$O/$lane.log" 2>&1
done
python "$Y" --workspace "$W" --helper "$S/goal-css56/original-census.py" --native "$B" \
    --font /usr/share/fonts/truetype/noto/NotoSansSymbols2-Regular.ttf --prior "$P" \
    --output "$O/symbols-fallback.json.gz" >"$O/symbols-fallback.log" 2>&1
python - "$D/targeted" "$O" <<'PY'
import gzip,hashlib,json,sys
from pathlib import Path
plan,out=map(Path,sys.argv[1:])
q=json.loads((plan/"targeted-plan.json").read_bytes())
report={}
for lane,m in q["lanes"].items():
    originals=set(m["candidates"])
    p=out/(lane+".json.gz")
    evidence=json.loads(gzip.decompress(p.read_bytes()))
    ids=set(evidence["new_verified_ids"])
    assert ids<=originals
    report[lane]={"matched":len(ids),"candidates":len(originals),"missing":sorted(originals-ids),"proof_sha256":hashlib.sha256(p.read_bytes()).hexdigest()}
(out/"replay-index.json").write_text(json.dumps(report,sort_keys=True,indent=2)+"\n")
print({k:(v["matched"],v["candidates"]) for k,v in report.items()})
PY
