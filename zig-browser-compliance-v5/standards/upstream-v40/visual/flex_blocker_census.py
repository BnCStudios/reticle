"""Retain exact first admission diagnostics for the sealed flex test-side cohort."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT=next(p for p in Path(__file__).resolve().parents if (p/"zig-browser-compliance-v5"/"standards"/"wide_css.py").is_file())
sys.path.insert(0,str(ROOT/"zig-browser-compliance-v5"/"standards"))
from wide_css import REVISION,git_blobs,verified_bytes,safety
GATE=re.compile(r"CSS admission refused: normalized rule (\d+), byte (\d+): (\w+)")
TERMINAL=re.compile(r"zig-styled-browser: (\w+)")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary",required=True,type=Path)
    p.add_argument("--roster",required=True,type=Path)
    p.add_argument("--output",required=True,type=Path)
    p.add_argument("--jobs",type=int,default=4,choices=range(1,9))
    a=p.parse_args()
    root=ROOT/"wpt-css-corpus-v12"/("wpt-"+REVISION)
    pinned=git_blobs(ROOT/"chromium-reference-local/wpt-official-v7/source")
    rows=json.loads(a.roster.read_text())
    assert rows["wpt_revision"]==REVISION and len(rows["results"])==608
    cmd=[str(a.binary.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport","800","600"]
    def one(row):
        path=row["test"]
        meta=pinned[path]
        assert row["test_blob"]==meta[1]
        raw=verified_bytes(root/path,meta)
        assert not safety(raw)
        b=subprocess.run(cmd,input=raw,capture_output=True,timeout=15)
        text=b.stderr.decode()
        result={"test":path,"sha256":sha256(raw).hexdigest(),"exit":b.returncode,"stdout_bytes":len(b.stdout)}
        if b.returncode:
            assert b.returncode==1 and not b.stdout,(path,b.returncode)
            terminal=TERMINAL.search(text)
            assert terminal,text
            result["terminal"]=terminal[1]
            gate=GATE.search(text)
            if gate:
                result["normalized_rule"]=int(gate[1]);result["normalized_byte"]=int(gate[2]);result["reason"]=gate[3]
            else:
                result["reason"]=terminal[1]
        else:
            assert b.stdout and not b.stderr
            result["reason"]="frame_emitted"
        return result
    with ThreadPoolExecutor(max_workers=a.jobs) as pool:
        scanned=list(pool.map(one,rows["results"]))
    dump={"scope":"First terminal blocker, test side only; downstream causes not diagnosed",
          "wpt_revision":REVISION,"binary_sha256":sha256(a.binary.read_bytes()).hexdigest(),
          "selected":len(scanned),"summary":dict(Counter(d["reason"] for d in scanned)),"results":scanned}
    a.output.write_text(json.dumps(dump,indent=2)+"\n")
    print(dump["summary"])

if __name__=="__main__":
    main()
