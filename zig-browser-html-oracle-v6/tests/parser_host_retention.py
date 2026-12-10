#!/usr/bin/env python3
"""Byte-diff all previously scored native parser CLI invocations."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
from wide_html import load_inventory, object_id, split_fixture_fields


def digest(data):
    return hashlib.sha256(data).hexdigest()


def main():
    p=argparse.ArgumentParser()
    for k in ("wpt","git","ledger","base","candidate","out"):
        p.add_argument("--"+k,type=Path,required=True)
    args=p.parse_args()
    current=args.ledger.read_bytes()
    ledger=json.loads(gzip.decompress(current)) if current.startswith(b"\x1f\x8b") else json.loads(current)
    fixtures={}
    for path, blob in load_inventory(args.git):
        body=(args.wpt/path).read_bytes()
        assert object_id(body)==blob
        for i, fields in enumerate(split_fixture_fields(body),1):
            key=f"{Path(path).name}:{i:04d}"
            assert key not in fixtures
            fixtures[key]=fields["data"].removesuffix(b"\n")
    jobs=[]
    for mode, proof in ledger["proof_by_mode"].items():
        if mode=="default_inert":
            command="snapshot-dom"
            stored=proof["verified_source_sha256_by_id"]
        elif mode=="scripting_flag_enabled_inert":
            command="snapshot-parse-scripting-enabled"
            stored={k:r["source_sha256"] for k,r in proof["source_and_tree_sha256_by_id"].items()}
        else:
            command=mode
            assert command in ("snapshot-parse-inert","snapshot-parser-writes")
            stored={r["id"]:r["source_sha256"] for r in proof}
        for k,sha in stored.items():
            assert digest(fixtures[k])==sha
            jobs.append((k,command,fixtures[k]))
    assert len({j[0] for j in jobs})==len(jobs)==ledger["current_verified"]

    def run(job):
        key,mode,raw=job
        calls=[subprocess.run([str(executable),mode],input=raw,capture_output=True,timeout=10) for executable in (args.base,args.candidate)]
        a,b=calls
        unchanged=(a.returncode,a.stdout,a.stderr)==(b.returncode,b.stdout,b.stderr) and a.returncode==0
        return {"id":key,"mode":mode,"source_sha256":digest(raw),"matched":unchanged,
                "base_stdout_sha256":digest(a.stdout),"candidate_stdout_sha256":digest(b.stdout)}

    with ThreadPoolExecutor(4) as pool:
        results=list(pool.map(run,jobs))
    matched=sum(r["matched"] for r in results)
    out={"revision":ledger["revision"],"ledger_sha256":digest(current),
         "baseline_sha256":digest(args.base.read_bytes()),"native_sha256":digest(args.candidate.read_bytes()),
         "total":len(results),"matched":matched,"results":results}
    args.out.write_text(json.dumps(out,ensure_ascii=True,indent=2)+"\n")
    print(f"{matched}/{len(results)} previously scored parser CLI invocations were byte-identical")
    return int(len(results)!=matched)


if __name__=="__main__":
    raise SystemExit(main())
