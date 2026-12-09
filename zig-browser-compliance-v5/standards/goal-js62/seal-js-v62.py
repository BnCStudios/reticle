#!/usr/bin/env python3
"""Join disjoint audited original Test262 cohorts, binding source and required modes."""
import gzip, hashlib, json, subprocess, sys
from collections import defaultdict
from pathlib import Path

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read(path):
    raw=path.read_bytes()
    return json.loads(gzip.decompress(raw) if path.suffix==".gz" else raw)

def main():
    src, repo, binary = (Path(n).resolve() for n in sys.argv[1:4])
    p=Path(__file__).resolve().parent
    pin="169bb1606b2fa39589677883e833eb5ebf210cd9"
    chromium="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
    native=digest(binary)
    assert native=="949f16e8289cbc9482a4f3cf300f71b3c1f9f1e3e97bee1c61d81018f78aeeae"
    proofs={k:p/k for k in ("prior-ids.json.gz","prior-5018.json","prior-v48-added.json.gz",
                          "uri-pinned-replay.json.gz","replay-uri-closed-final.json.gz")}
    old=read(proofs["prior-ids.json.gz"])
    bounds=read(proofs["prior-5018.json"])
    old_add=read(proofs["prior-v48-added.json.gz"])
    core=read(proofs["uri-pinned-replay.json.gz"])
    coverage=read(proofs["replay-uri-closed-final.json.gz"])
    assert len(set(old))==len(old)==5384
    assert hashlib.sha256(gzip.decompress(proofs["prior-ids.json.gz"].read_bytes())).hexdigest()==coverage["prior_ids_sha256"]
    assert bounds["pin"]==old_add["revision"]==core["revision"]==coverage["pin"]==pin
    assert bounds["chromium_sha256"]==core["chromium_sha256"]==coverage["browser"]["sha256"]==chromium
    assert bounds["native_sha256"]==old_add["native_sha256"]==core["binaries"]["candidate"]==coverage["native_sha256"]==native
    assert bounds["prior_files"]==bounds["verified"]==5018 and not bounds["lost"] and not bounds["gaps"]
    assert old_add["required_additions"]==old_add["retained_additions"]==375 and not old_add["gaps"]
    assert bounds["verified"]-9+old_add["retained_additions"]==len(old)==old_add["canonical_prior_total"]==coverage["prior"]
    assert all(row["ok"] and row["path"] in old for row in old_add["rows"])
    assert set(coverage["default_harness_sha256"])=={"sta.js","assert.js"}
    first=set(core["new_both_mode_passes"]); second=set(coverage["verified_ids"])
    assert len(first)==99 and len(second)==973 and not first.intersection(second) and not (first|second).intersection(old)
    assert not core["baseline_passes"] and not core["lost_both_mode_passes"]
    first_rows=defaultdict(dict)
    for row in core["results"]:
        if row["path"] in first:
            assert row["mode"] not in first_rows[row["path"]] and row["candidate_match"] and not row["baseline_match"]
            assert row["candidate"]["assertion_failed"] is False
            first_rows[row["path"]][row["mode"]]=row
    assert all(set(v)=={"sloppy","strict"} for v in first_rows.values()) and set(first_rows)==first
    second_rows=defaultdict(set)
    for row in coverage["results"]:
        assert row["path"] in second and row["mode"] not in second_rows[row["path"]]
        assert row["chromium"]==row["zig"]=="match" and row["includes"]==[]
        assert row["chromium_observed"]["entered"] and not row["zig_observed"]["assertion_failed"]
        assert row["zig_observed"]["assertions"]==row["chromium_observed"]["assertions"]==row["expectation"]["assertions"]>0 and row["syntactic_host_assertions"]>0
        second_rows[row["path"]].add(row["mode"])
    assert len(coverage["results"])==1946 and set(second_rows)==second
    for n,modes in second_rows.items():
        assert modes==set(coverage["admitted_details"][n]["modes"])=={"non_strict","strict"}
    tree=subprocess.check_output(["git","-C",str(repo),"ls-tree","-r",pin,"test"],text=True)
    blobs={line.split("\t",1)[1]:line.split()[2] for line in tree.splitlines()}
    assert (first|second|set(old))<=blobs.keys()
    assert sum(n.endswith(".js") and not n.endswith("_FIXTURE.js") for n in blobs)==53832
    objects=subprocess.check_output(["git","-C",str(repo),"cat-file","--batch"],input="".join(blobs[n]+"\n" for n in sorted(first|second)).encode())
    at=0
    for n in sorted(first|second):
        end=objects.index(b"\n",at); sha,kind,length=objects[at:end].decode().split()
        assert sha==blobs[n] and kind=="blob"
        end+=1; size=int(length); raw=objects[end:end+size];at=end+size+1
        assert objects[at-1]==10
        source=hashlib.sha256(raw).hexdigest()
        if n in first:
            assert all(row["bytes_sha256"]==source for row in first_rows[n].values()),n
        else:
            meta=coverage["admitted_details"][n]
            assert meta["sha256"]==source and meta["blob"]==sha,n
    assert at==len(objects)
    for n,sha in (("vm.zig","a96eaacf018d0bfda7225b657512e27238f70392"),("uri_codec.zig","ce43c0a851c2c8fb461923675c41eb3e095ae116")):
        assert subprocess.check_output(["git","hash-object",str(src/"zig-browser-js-core-v4/src"/n)],text=True).strip()==sha
    both=sorted(first|second|set(old))
    out={"revision":pin,"chromium_sha256":chromium,"native_test_harness_sha256":native,"population":53832,
         "previous":5384,"retained":5384,"added":len(first|second),"new_runtime_passes":len(first),
         "newly_measured_preexisting":len(second),"verified":len(both),"pct":100*len(both)/53832,
         "scope":"Original standalone Test262 files, required modes, excludes harness self-tests; not browser Web APIs.",
         "proof_sha256":{k:digest(v) for k,v in proofs.items()},"verified_paths":both}
    (p/"release-js-progress.json").write_text(json.dumps(out,indent=2)+"\n")
    print({k:v for k,v in out.items() if k!="verified_paths"})
if __name__=="__main__": main()
