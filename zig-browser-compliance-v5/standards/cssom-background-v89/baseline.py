"""Check the unchanged predecessor binary's result for every projected native request."""
import gzip, hashlib, json, subprocess, sys
from pathlib import Path
fixture, native, out = map(Path, sys.argv[1:])
report = json.loads(gzip.decompress(fixture.read_bytes()))
rows = []
for r in report["results"]:
    results = []
    for group in r["calls"]:
        for call in group["projected_assertions"]:
            p = subprocess.run([str(native)],input=json.dumps(call["request"]).encode(),capture_output=True,timeout=5)
            actual = json.loads(p.stdout) if p.returncode==0 else {"exit": p.returncode}
            results.append(dict(expected=call["expected"],actual=actual,match=all(actual.get(k)==v for k,v in call["expected"].items())))
    rows.append(dict(id=r["id"],pass_=all(x["match"] for x in results),checks=results))
out.write_bytes(gzip.compress((json.dumps(dict(native_sha256=hashlib.sha256(native.read_bytes()).hexdigest(),results=rows),sort_keys=True)+"\n").encode(),mtime=0))
for row in rows:
    print(row["id"], row["pass_"])
