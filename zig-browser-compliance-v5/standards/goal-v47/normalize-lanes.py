"""Normalize exact retained staged proofs; require source pin, reference, binary and complete modes."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from wide_js import inventory,all_blobs,PIN
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("repo","harness","input","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    d=json.loads(a.input.read_bytes())
    native=sha256(a.harness.read_bytes()).hexdigest()
    assert d.get("pin",d.get("test262_revision"))==PIN and d["chromium_sha256"]==CHROME
    assert d.get("candidate_sha256",d.get("native_sha256"))==native
    math="candidate_sha256" in d
    tree=dict(inventory(a.repo))
    assert len(tree)==54126
    raw_rows=d["runs"]
    paths={r["path"] for r in raw_rows}
    raw_by_path={path:sha256(raw).hexdigest() for path,oid,raw in all_blobs(a.repo,[(k,tree[k]) for k in sorted(paths)])}
    details={}; rows=[]; grouped=defaultdict(list)
    for item in raw_rows:
        path=item["path"]; mode={"sloppy":"non_strict","strict":"strict","non_strict":"non_strict"}[item["mode"]]
        h=item["sha256" if math else "exact_sha256"]
        assert h==raw_by_path[path]
        good=item["candidate_match" if math else "match"]
        ref=item["chromium"]; zx=item["candidate" if math else "native"]
        if good:
          assert ref["error"] is None and zx["error_name"] is None and ref["assertions"]==zx["assertions"]
          assert not zx["assertion_failed"] and not ref.get("assertion_failed",False)
        info=details.setdefault(path,dict(blob=tree[path],sha256=h,modes=[]))
        assert mode not in info["modes"]
        info["modes"].append(mode)
        row=dict(path=path,mode=mode,zig="match" if good else "engine_gap",chromium="match" if good else "uncredited",
                 helper=item.get("helper",item.get("property_helper",False)),zig_observed=zx,chromium_observed=ref)
        rows.append(row);grouped[path].append(row)
    good=sorted(k for k,v in grouped.items() if all(r["zig"]=="match" for r in v))
    if not math:
      assert good==d["whole_files_matched"]
    payload=dict(pin=PIN,browser={"sha256":CHROME},native_sha256=native,standalone=53832,
                 admitted_details=details,admitted_files=len(details),attempted_modes=len(rows),
                 verified_ids=good,verified_all_required_modes=len(good),results=rows)
    a.output.write_text(json.dumps(payload,indent=2)+"\n")
    print(f"{a.input.name}: {len(good)} complete files")
if __name__=="__main__":main()
