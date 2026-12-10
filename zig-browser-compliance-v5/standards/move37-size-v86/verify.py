#!/usr/bin/env python3
"""Compare scoped native size containment with pinned Chromium and unchanged WPT."""
import argparse
from collections import Counter
from hashlib import sha1, sha256
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
REV = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
WPT_CASE = "/css/css-conditional/container-queries/container-units-rule-cache.html"
BASE = "body{margin:0;background:white}.host{container-type:size;width:140px;height:120px;background:yellow}.target{background:lime}"
FRAME = '<div class="host"><div class="target"></div></div>'
CSP = ("default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; "
       "img-src 'none'; connect-src 'none'; object-src 'none'; base-uri 'none'")
SIZE = (512,400)

def sha(data):
    return sha256(data).hexdigest()

def html(css, markup=FRAME):
    return ('<!doctype html><html><head><style>'+BASE+css+'</style></head><body>'+markup+'</body></html>').encode()

def reference(browser, source, path, measure=None):
    url = "https://fixture.invalid" + path
    ctx = browser.new_context(offline=True, java_script_enabled=False, service_workers="block",
                              viewport={"width":SIZE[0], "height":SIZE[1]}, device_scale_factor=1)
    try:
        ctx.route("**/*", lambda r: r.fulfill(status=200,body=source,
             headers={"content-type":"text/html","content-security-policy":CSP}) if r.request.url==url else r.abort())
        page = ctx.new_page()
        assert page.goto(url).ok
        img = Image.open(BytesIO(page.screenshot())).convert("RGB")
        observed = page.locator(measure).evaluate_all("(els) => els.map(e => e.getBoundingClientRect().height)") if measure else None
        return {"sha256":sha(img.tobytes()), "nonuniform":img.getcolors(maxcolors=1) is None, "observedHeights": observed}
    finally:
        ctx.close()

def native(exe, source, opt=True, raster=True):
    args = [str(exe),"snapshot","--certify-static","--fixed-first-frame","--standards-body-flow",
            "--viewport",str(SIZE[0]),str(SIZE[1])]
    if opt:
        args.append("--container-first-frame")
    r = subprocess.run(args,input=source,capture_output=True,check=False,timeout=16)
    if r.returncode:
        assert not r.stdout, r.stderr
        return {"status":"refused", "reason":r.stderr.decode().strip(), "stdout_bytes":0}
    data = json.loads(r.stdout)
    observed = {"status":"rendered", "snapshot_sha256":sha(r.stdout), "container_receipt":data["certificate"].get("container_frame")}
    if not raster:
        return observed
    with TemporaryDirectory() as d:
        svg, png = [Path(d)/x for x in ("frame.svg","frame.png")]
        svg.write_text(data["svg"])
        subprocess.run(["inkscape",str(svg),"--batch-process","--export-area-page",
                        f"--export-filename={png}"],capture_output=True,check=True,timeout=18)
        image = Image.open(png).convert("RGB")
        assert image.size == SIZE
        observed["sha256"] = sha(image.tobytes())
    return observed

def authentic(wpt, row, side):
    data = (wpt/row[side]).read_bytes()
    assert sha(data) == row[side+"_sha256"]
    assert sha1(f"blob {len(data)}\0".encode()+data).hexdigest() == row[side+"_blob"]
    assert not re.search(rb'<script\b',data,re.I)
    return data

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline","candidate","chromium","wpt","prior","out"):
        p.add_argument("--"+name, type=Path, required=True)
    a = p.parse_args()
    bins = {k:str(getattr(a,k).resolve()) for k in ("baseline","candidate","chromium")}
    pins = {k:sha(Path(v).read_bytes()) for k,v in bins.items()}
    assert pins["chromium"] == PIN
    assert sha(a.prior.read_bytes()) == "7afce7adfdde4c76dabd8862f8b2d3db56917e19739d4c9485efd1a7d1e4382c"
    prior = json.loads(a.prior.read_bytes())
    assert prior["revision"] == REV and len(prior["rows"]) == 20
    inner = '<div class="host"><div class="host inner"><div class="target"></div></div><div class="target"></div></div>'
    sizer = ".inner{display:block;container-type:inline-size;width:100px;height:65px}"
    cases = {}
    for prop, want in {"50cqh":60, "50CQB":60,"50cqi":70,"50CQW":70,"50cqmin":60,"50cqmax":70,
                       "2.5cqh":3,"+50cqh":60,"0cqh":0}.items():
        cases["unit-"+prop] = (html(".target{height:"+prop+"}"),[want])
    for prop, want in {"25cqh":[30,30],"25cqi":[25,35],"40cqmin":[40,48],"30cqmax":[36,42]}.items():
        cases["axes-"+prop] = (html(sizer+".target{height:"+prop+"}",inner),want)
    cases.update({
        "block-content-not-border":(html(".host{height:120px;padding:8px 0;border:2px solid black;box-sizing:border-box}.target{height:50cqh}"),[50]),
        "content-box-padding-does-not-count":(html(".host{height:120px;padding:8px 0;border:2px solid black;box-sizing:content-box}.target{height:50cqh}"),[60]),
        "host-min-dominates-max":(html(".host{min-height:140px;max-height:100px}.target{height:25cqh}"),[35]),
        "explicit-style-still-cascades":(html(".host{height:180px!important}.target{height:50cqh}",FRAME.replace('class="host"','class="host" style="height:100px"')),[90]),
        "width-and-height-in-one-query":(html(sizer+".target{height:10px}@container (width >= 130px) and (height >= 110px){.target{height:22px}}",inner),[22,22]),
        "separate-nested-guards-select-separately":(html(sizer+".target{height:10px}@container (width < 120px){@container (height > 100px){.target{height:22px}}}",inner),[22,10]),
        "near-size-false-never-falls-back":(html(".inner{height:60px;width:100px}.target{height:10px}@container (height > 75px){.target{height:22px}}",inner),[10,22]),
        "size-host-own-length-uses-outer":(html(".inner{height:50cqh;width:100px}.target{height:25cqh}",inner),[15,30]),
        "different-sibling-host-lengths":(html(".host.second{height:160px}.target{height:25cqh}",FRAME+FRAME.replace('class="host"','class="host second"')),[30,40]),
        "ordinary-ancestor-between":(html(".middle{height:65px;width:100px}.target{height:25cqh}",FRAME.replace('<div class="target"></div>','<div class="middle"><div class="target"></div></div>')),[30]),
    })
    negative = {
        "no-block-axis-no-viewport-alias": html(".host{container-type:inline-size}.target{height:50cqh}"),
        "missing-ancestor-no-sibling-alias":html(".target{height:50cqh}",FRAME+'<div class="target"></div>'),
        "auto-size-host":html(".host{height:auto}.target{height:50cqh}"),
        "percentage-size-host":html(".host{height:50%}.target{height:50cqh}"),
        "fractional-result":html(".target{height:15.3cqh}"),
        "unproved-writing-mode":html(".host{writing-mode:vertical-rl}.target{height:50cqh}"),
        "declared-on-synthetic-root":b'<!doctype html><style>html{height:50cqh}.host{container-type:size;width:100px;height:100px}</style><div class=host></div>',
        "unproved-flex-ancestor":html(".host{display:flex}.target{height:50cqh}"),
        "inline-style-cannot-escape-host":html(".target{height:50cqh}",FRAME.replace('class="target"','class="target" style="height:100px"')),
        "host-cannot-use-self":html(".host{height:50cqh}.target{height:20px}"),
        "no-names-yet":html(".target{height:10px}@container shell (height>100px){.target{height:22px}}"),
    }
    res = {"pins":pins, "wpt_revision":REV, "prior_scope_sha256":sha(a.prior.read_bytes()),
           "viewport":SIZE,"authored":{},"refusals":{},"wpt_rows":[]}
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=bins["chromium"],chromium_sandbox=True,
          args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name,(doc,want) in cases.items():
            ref = reference(browser,doc,"/owned.html",".target")
            new = native(bins["candidate"],doc)
            old = native(bins["baseline"],doc,raster=False)
            assert native(bins["candidate"],doc,opt=False,raster=False)["status"] == "refused"
            assert old["status"] == "refused" and new["status"] == "rendered", (name,old,new)
            assert ref["observedHeights"] == want and ref["nonuniform"] and new["sha256"] == ref["sha256"], (name,want,ref,new)
            res["authored"][name] = {"source_sha256":sha(doc), "before":old,"after":new,"chromium":ref}
        for name,doc in negative.items():
            new = native(bins["candidate"],doc)
            assert new["status"] == "refused", (name,new)
            res["refusals"][name] = new
        for row in prior["rows"]:
            sides = {}
            for side in ("test","reference"):
                data = authentic(a.wpt,row,side)
                # Opt-in on author container declarations or at-rules, not
                # by test name; preserve ordinary style for plain references.
                opt = re.search(rb"@container\b|container-type\s*:",data,re.I) is not None
                content = ".half" if row["url"]==WPT_CASE else None
                sides[side] = {"doc_sha256":sha(data),"blob":row[side+"_blob"],"path":row[side],"opt_in":opt,
                   "old":native(bins["baseline"],data,opt=opt,raster=False),
                   "new":native(bins["candidate"],data,opt=opt),
                   "chrome":reference(browser,data,"/"+row[side],content)}
            lhs,rhs=(sides[k]["chrome"]["sha256"] for k in ("test","reference"))
            meaningful=any(x["chrome"]["nonuniform"] for x in sides.values())
            relation={"==":lhs==rhs,"!=":lhs!=rhs}[row["operator"]]
            matched=all(x["new"].get("sha256")==x["chrome"]["sha256"] for x in sides.values())
            verified=meaningful and relation and matched
            res["wpt_rows"].append({"id":row["url"],"sides":sides,"relation":row["operator"],
                                   "meaningful":meaningful,"relation_passes_chromium":relation,"verified":verified})
        browser.close()
    res["new_verified_ids"] = [r["id"] for r in res["wpt_rows"] if r["verified"]]
    res["wpt_test_rendered"] = sum(r["sides"]["test"]["new"]["status"]=="rendered" for r in res["wpt_rows"])
    res["wpt_dispositions"] = dict(Counter(
       "verified" if r["verified"] else
       "native_refused" if any(x["new"]["status"]=="refused" for x in r["sides"].values()) else
       "native_mismatch" for r in res["wpt_rows"]))
    assert res["new_verified_ids"] == [WPT_CASE],res["new_verified_ids"]
    witness = next(r for r in res["wpt_rows"] if r["id"]==WPT_CASE)
    assert witness["sides"]["test"]["old"]["status"]=="refused"
    assert [x["chrome"]["observedHeights"] for x in witness["sides"].values()]==[[50,100],[50,100]]
    a.out.write_text(json.dumps(res,indent=2,sort_keys=True)+"\n")
    print(len(res["authored"]), len(res["refusals"]), res["wpt_dispositions"], res["new_verified_ids"])

if __name__ == "__main__":
    main()
