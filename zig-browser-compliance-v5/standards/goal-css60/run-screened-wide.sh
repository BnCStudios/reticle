#!/usr/bin/env bash
# Use a diagnostic original preflight only to select URLs; re-observe every admitted test in exact final binary.
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
[[ $# = 7 ]] || { echo "usage: $0 WORKSPACE RELEASE CATALOG DIAGNOSTIC_RENDERER OLD_PREFLIGHT FINAL OUT_DIR" >&2; exit 2; }
W="$1"; R="$2"; C="$3"; X="$4"; F="$5"; B="$6"; O="$7"
P="$R/zig-browser-compliance-v5/standards/goal-css59/release-css-progress.json"
mkdir -p "$O"
python - "$P" "$C" "$X" "$F" "$B" "$O" <<'PY'
import gzip,hashlib,json,sys
from pathlib import Path
prior,catalog,diagnostic,pref,final,d=map(Path,sys.argv[1:])
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
old=json.loads(gzip.decompress(pref.read_bytes()));q=json.loads(catalog.read_bytes());ledger=json.loads(prior.read_bytes())
assert old["prior_sha256"]==sha(prior) and old["native_sha256"]==sha(diagnostic)!=sha(final)
assert old["inventory_sha256"]==q["inventory_sha256"]==ledger["inventory_sha256"]
assert old["revision"]==q["revision"]==ledger["revision"] and old["denominator"]==q["denominator"]==40514
assert old["chromium_sha256"]==ledger["chromium_sha256"] and old["profile_plain_noto"] and not old["profile_ahem_bold"]
cat={r["url"]:r for r in q["results"]}
want=set(cat)-set(ledger["verified_urls"])
assert len(old["results"])==len(want)==len({r["url"] for r in old["results"]})
ids=[]
for r in old["results"]:
    id=r["url"]
    assert id in want and all(r[k]==v for k,v in cat[id].items())
    if all(s=="admitted" for s in r["preflight"].values()): ids.append(id)
assert len(ids)==old["admitted_count"]
p=d/"wide-screened-ids.txt";p.write_text("".join(id+"\n" for id in sorted(ids)))
report={"score":False,"diagnostic_only":True,"diagnostic_renderer_sha256":sha(diagnostic),"diagnostic_preflight_sha256":sha(pref),
        "diagnostic_originals_screened":len(want),"diagnostic_originals_admitted":len(ids),
        "candidate_renderer_sha256":sha(final),"selected_url_list_sha256":sha(p),
        "method":"Run exact final preflight again on every diagnostic admission, then fresh native+Chromium rasters; never inherit a diagnostic pass."}
(d/"wide-screened-provenance.json").write_text(json.dumps(report,sort_keys=True,indent=2)+"\n")
PY
python "$D/static-census.py" --workspace "$W" --release "$R" --prior "$P" --catalog "$C" --native "$B" \
  --include-plain --font-plain --jobs 2 --batch --ids-file "$O/wide-screened-ids.txt" \
  --output "$O/wide-final-full.json.gz" >"$O/wide-final.log" 2>&1
python "$D/compact-evidence.py" "$O/wide-final-full.json.gz" "$O/wide-final.json.gz"
