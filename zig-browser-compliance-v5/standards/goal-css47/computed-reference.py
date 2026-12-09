"""Observe actual official Chromium helper outcomes on the prioritized computed roster."""
import argparse
from collections import Counter
from hashlib import sha256
import importlib.util,json
from pathlib import Path

spec=importlib.util.spec_from_file_location("opportunity",Path(__file__).with_name("computed-opportunity.py"))
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
s=m.s

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--roster",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    b=a.chromium.resolve(strict=True)
    if sha256(b.read_bytes()).hexdigest()!=s.CHROME:raise ValueError("Wrong pinned Chromium")
    d=json.loads(a.roster.read_bytes()); assert d["revision"]==s.REVISION
    roster=[r for r in d["results"] if r["tier"].startswith("priority_")]
    assert len(roster)==83
    old_helpers,old_name=s.HELPERS,s.expected_name
    try:
        s.HELPERS=m.HELPERS
        s.expected_name=lambda c: "Property "+c["property"]+" value '"+c["specified"]+"'"+(" "+c["title"] if c["title"] else "")
        result=s.chromium_run(b,roster,[])
    finally:s.HELPERS,s.expected_name=old_helpers,old_name
    rows=[{**r,"chromium":result[r["id"]]} for r in roster]
    m.write_json(a.output,{"revision":s.REVISION,"scope":"Reference-only full original helper runs; no native run or CSS parity credit.",
       "chromium_sha256":s.CHROME,"roster_sha256":sha256(a.roster.read_bytes()).hexdigest(),
       "counts":dict(Counter(r["chromium"]["status"] for r in rows)),"results":rows})
    print({k:sum(r["chromium"]["status"]==k for r in rows) for k in {r["chromium"]["status"] for r in rows}},flush=True)
if __name__=="__main__":main()
