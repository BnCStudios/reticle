"""Reference-only map and refusal diagnostics for the exact closed container slice."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha1, sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from PIL import Image
from playwright.sync_api import sync_playwright

p = argparse.ArgumentParser(description=__doc__)
for field in ("baseline_report", "chromium", "candidate", "corpus", "out"):
    p.add_argument(field,type=Path)
a = p.parse_args()
prior = json.loads(a.baseline_report.read_text())
assert prior["revision"] == "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
assert len(prior["rows"]) == 20
assert sha256(a.chromium.read_bytes()).hexdigest() == "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SIZE=(512,400)
flags=["snapshot","--certify-static","--fixed-first-frame","--standards-body-flow","--viewport",str(SIZE[0]),str(SIZE[1])]
data = {}
def exact(r,side):
    path=a.corpus/r[side]
    body=path.read_bytes()
    assert sha256(body).hexdigest()==r[side+"_sha256"]
    assert sha1(f"blob {len(body)}\0".encode()+body).hexdigest()==r[side+"_blob"]
    assert not re.search(rb'<script\b',body,re.I)
    return body

def run_job(item):
    r, side=item
    body=exact(r,side)
    cq=re.search(rb'@container\b',body,re.I) is not None
    args=[str(a.candidate),*flags,*(["--container-first-frame"] if cq else [])]
    proc=subprocess.run(args,input=body,capture_output=True,timeout=20)
    if proc.returncode:
        assert not proc.stdout
        return (r[side], {"reason":proc.stderr.decode().splitlines()[0],"status":"refused",
                          "container_option":cq,
                          "explicit_shell":all(re.search(rb"<"+tag+rb"\b",body,re.I) for tag in (b"html",b"head",b"body")),
                          "inline_style":bool(re.search(rb"\bstyle\s*=",body,re.I))})
    return (r[side], {"status":"rendered","container_option":cq})

with ThreadPoolExecutor(6) as workers:
    data.update(workers.map(run_job,((r,side) for r in prior["rows"] for side in ("test","reference"))))

csp=("default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; img-src 'none'; "
     "connect-src 'none'; object-src 'none'; base-uri 'none'")
obs={}
with sync_playwright() as pw:
    browser = pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,
                                  args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    for r in prior["rows"]:
        for side in ("test","reference"):
            path=r[side]
            if path in obs:
                continue
            raw=exact(r,side)
            url="https://fixture.invalid/"+path
            ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
                                     viewport={"width":SIZE[0],"height":SIZE[1]},device_scale_factor=1)
            def route(res):
                if res.request.url==url:
                    res.fulfill(status=200,headers={"content-type":"text/html","content-security-policy":csp},body=raw)
                else:
                    res.abort()
            ctx.route("**/*",route)
            page=ctx.new_page()
            assert page.goto(url).ok
            im=Image.open(BytesIO(page.screenshot())).convert("RGB")
            assert im.size==SIZE
            obs[path]=(sha256(im.tobytes()).hexdigest(),im.getcolors(maxcolors=1) is None)
            ctx.close()
    browser.close()
rows=[]
for r in prior["rows"]:
    test,reference=r["test"],r["reference"]
    t,f=obs[test],obs[reference]
    truth=t[0]==f[0]
    ok=truth if r["operator"]=="==" else not truth
    rows.append({"test":test,"reference":reference,"operator":r["operator"],
                 "test_native":data[test],"reference_native":data[reference],"chromium_test_rgb_sha256":t[0],
                 "chromium_reference_rgb_sha256":f[0],"reference_matches_upstream":ok and (t[1] or f[1]),
                 "test_sha256":r["test_sha256"],"reference_sha256":r["reference_sha256"]})
counts=Counter((r["test_native"]["status"],r["reference_native"]["status"]) for r in rows)
report={"scope":"Exact closed original tests in reference-only map; no native or WPT scoring credit.",
        "candidate_sha256":sha256(a.candidate.read_bytes()).hexdigest(),"chromium_sha256":sha256(a.chromium.read_bytes()).hexdigest(),
        "upstream_revision":prior["revision"],"reference_matches":sum(r["reference_matches_upstream"] for r in rows),
        "native_pairs":{" / ".join(key):val for key,val in counts.items()},"rows":rows}
a.out.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
