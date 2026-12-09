"""Replay the frozen non-positioning/non-flex HTML-admission-exit stratum of static CSS WPT."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

S=Path(__file__).resolve().parents[1]
R=S.parents[1]
sys.path.insert(0,str(S))
from wide_css import REVISION,git_blobs,verified_bytes,safety,write_json,serve,WIDTH,HEIGHT,pair_status
from wide_css_batch_v16 import seal
spec=importlib.util.spec_from_file_location("exact_capture",S/"upstream-v40"/"visual"/"upstream_capture.py")
capture=importlib.util.module_from_spec(spec)
spec.loader.exec_module(capture)
ORACLE=R/"wide-conformance-v40/default-css.json"
INVENTORY=R/"wide-conformance-v16/css-inventory-v15.json"
TREE=R/"chromium-reference-local/wpt-official-v7/source"
SOURCE=R/"wpt-css-corpus-v12"/("wpt-"+REVISION)
EXITS={"UnclosedElement","UnsupportedEndTag","UnsupportedAttributeSyntax","UnsupportedElement","UnsupportedTextEntity"}
EXCLUDED={"css-anchor-position","css-flexbox","css-grid","css-gaps","css-position","selectors"}
GATE=re.compile(r"CSS admission refused: normalized rule (\d+), byte (\d+): (\w+)")
TERMINAL=re.compile(r"zig-styled-browser: (\w+)")


def roster(blobs):
    enrolled={r["url"]:r for r in seal(INVENTORY,blobs)}
    reference=json.loads(ORACLE.read_bytes())
    assert reference["wpt_revision"]==REVISION and reference["chromium_sha256"]==capture.CHROME_PIN
    assert len(reference["results"])==len(enrolled)
    seen=set()
    selected=[]; other=Counter()
    for row in sorted(reference["results"],key=lambda r:r["url"]):
        key=row["url"]; exact=enrolled[key]
        assert key not in seen and all(row[k]==v for k,v in exact.items())
        seen.add(key)
        old={side:row["zig"].get("details",{}).get(side,{}).get("error") for side in ("test","reference")}
        if not EXITS.intersection(old.values()):
            other["no_historical_markup_exit"]+=1
            continue
        if row["test"].split("/")[1] in EXCLUDED:
            other["other_lane"]+=1
            continue
        selected.append({**exact,"historical_markup_exits":old,"archived_chromium":row["chromium"]})
    assert seen==set(enrolled)
    return selected,other


def read_row(row,blobs):
    result={}
    for side in ("test","reference"):
        name=row[side]
        data=verified_bytes(SOURCE/name,blobs[name])
        assert row[side+"_blob"]==blobs[name][1]
        if safety(data):
            raise ValueError(f"Static gate changed: {name}")
        result[side]=data
    return result


def intake(binary,data,profile,raster):
    cmd=[str(binary),"snapshot","--viewport",str(WIDTH),str(HEIGHT),*profile]
    out=subprocess.run(cmd,input=data,capture_output=True,timeout=90)
    if out.returncode:
        stderr=out.stderr.decode()
        terminal=TERMINAL.search(stderr)
        if not terminal or out.returncode!=1 or out.stdout:
            raise ValueError(("non-atomic native status",out.returncode,stderr))
        receipt={"status":"refused","terminal":terminal[1],"source_sha256":sha256(data).hexdigest()}
        if gate:=GATE.search(stderr):
            receipt.update(rule=int(gate[1]),byte=int(gate[2]),reason=gate[3])
        return receipt,None
    if out.stderr:
        raise ValueError("Successful frame has diagnostics")
    frame=json.loads(out.stdout)
    cert=frame.get("certificate")
    source_hash=sha256(data).hexdigest()
    if profile and (not cert or cert["document_sha256"]!=source_hash):
        raise ValueError("Certification source receipt is missing or inconsistent")
    picture=frame["svg"]
    capture.svg_check(picture)
    with TemporaryDirectory(prefix="css-markup-v45-") as tmp:
        svg=Path(tmp)/"frame.svg"; png=Path(tmp)/"frame.png"
        svg.write_text(picture)
        subprocess.run([str(raster),str(svg),"--export-area-page",f"--export-width={WIDTH}",
                        f"--export-height={HEIGHT}",f"--export-filename={png}"],check=True,capture_output=True,timeout=60)
        pix=capture.pixels(png.read_bytes())
    observed={"status":"frame","source_sha256":source_hash,"rgb_sha256":sha256(pix[0]).hexdigest()}
    if cert:
        observed.update(certificate_scope=cert["scope"],css_receipt_sha256=cert["source_sha256"],
                        admitted_rules=cert["rules_admitted"])
    return observed,pix


def capture_chromium(browser,port,path):
    from wide_css import CSP
    origin=f"http://127.0.0.1:{port}"
    with browser.new_context(java_script_enabled=False,service_workers="block",device_scale_factor=1,
                             viewport={"width":WIDTH,"height":HEIGHT}) as ctx:
        hits=[]; denied=[]
        def route(r):
            if r.request.url==origin+"/"+path and r.request.method=="GET":
                hits.append(r.request.url);r.continue_()
            else:
                denied.append(r.request.url);r.abort()
        ctx.route("**/*",route)
        page=ctx.new_page()
        response=page.goto(origin+"/"+path,timeout=55000,wait_until="load")
        if not response or not response.ok or response.headers.get("content-security-policy")!=CSP:
            raise ValueError("Pinned static response did not arrive with its policy")
        shot=page.screenshot(timeout=55000)
        if hits!=[origin+"/"+path] or denied:
            raise ValueError("Unexpected network request in static replay")
        return capture.pixels(shot)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary",type=Path,required=True)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--rasterizer",type=Path,default=Path("/usr/bin/inkscape"))
    p.add_argument("--legacy",action="store_true")
    p.add_argument("--recover-static-html",action="store_true")
    p.add_argument("--jobs",type=int,default=6,choices=range(1,9))
    a=p.parse_args()
    binary=a.binary.resolve(strict=True)
    native_sha=sha256(binary.read_bytes()).hexdigest()
    chrome=a.chromium.resolve(strict=True)
    if sha256(chrome.read_bytes()).hexdigest()!=capture.CHROME_PIN:
        raise ValueError("Pinned Chromium byte identity differs")
    if a.legacy and a.recover_static_html:
        p.error("Recovered HTML requires certified standards body flow")
    profile=() if a.legacy else tuple(capture.PROFILE)+(("--recover-static-html",) if a.recover_static_html else ())
    blobs=git_blobs(TREE)
    rows,nonselected=roster(blobs)
    print(json.dumps({"selected":len(rows),"mode":profile,"excluded":nonselected}),flush=True)
    def scan(row):
        data=read_row(row,blobs)
        receipts={}; shots={}
        for side in ("test","reference"):
            try:
                receipts[side],shots[side]=intake(binary,data[side],profile,a.rasterizer)
            except (OSError, ValueError, KeyError, subprocess.SubprocessError) as err:
                receipts[side]={"status":"error","error":type(err).__name__,"source_sha256":sha256(data[side]).hexdigest()}
                shots[side]=None
        if all(v is not None for v in shots.values()):
            native=pair_status(shots["test"],shots["reference"],row["operator"])
        else:
            native={"status":"error" if any(v["status"]=="error" for v in receipts.values()) else "unsupported"}
        return {**row,"native":native,"native_sides":receipts,"fresh_chromium":{"status":"not_attempted"},"passed":False}
    with ThreadPoolExecutor(max_workers=a.jobs) as pool:
        results=list(pool.map(scan,rows))
    candidates=[r for r in results if r["native"]["status"]=="pass" and r["archived_chromium"]["status"]=="pass"]
    print(json.dumps({"native":Counter(r["native"]["status"] for r in results),"fresh_chromium_candidates":len(candidates)}),flush=True)
    if candidates:
        from playwright.sync_api import sync_playwright
        server,worker,pages=serve()
        try:
            with TemporaryDirectory(prefix="css-markup-chromium-") as d,sync_playwright() as pw:
                browser=pw.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,
                    args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                          "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
                try:
                    for row in candidates:
                        data=read_row(row,blobs)
                        paths={side:row[side+"_blob"]+"-"+side+".html" for side in ("test","reference")}
                        for side in paths:
                            pages["/"+paths[side]]=data[side]
                        from playwright.sync_api import Error as PlaywrightError
                        try:
                            shots={side:capture_chromium(browser,server.server_port,paths[side]) for side in paths}
                            observed=pair_status(shots["test"],shots["reference"],row["operator"])
                        except (PlaywrightError, OSError, ValueError) as err:
                            observed={"status":"error","error":type(err).__name__}
                        row["fresh_chromium"]=observed
                        row["passed"]=observed["status"]=="pass"
                finally:
                    browser.close()
        finally:
            server.shutdown();server.server_close();worker.join()
    assert sha256(binary.read_bytes()).hexdigest()==native_sha
    summary={"selected":len(results),"outside_stratum":dict(nonselected),
        "archived_chromium":dict(Counter(r["archived_chromium"]["status"] for r in results)),
        "native":dict(Counter(r["native"]["status"] for r in results)),
        "native_side_first_terminal":dict(Counter(v["terminal"] for r in results for v in r["native_sides"].values() if v["status"]=="refused")),
        "native_side_detailed_reason":dict(Counter(v["reason"] for r in results for v in r["native_sides"].values() if "reason" in v)),
        "fresh_chromium":dict(Counter(r["fresh_chromium"]["status"] for r in results)),
        "verified":sum(r["passed"] for r in results)}
    write_json(a.output,{"revision":REVISION,"native_sha256":native_sha,"profile":profile,
        "chromium_sha256":capture.CHROME_PIN,"style_population":40514,"static_eligible_population":4716,
        "source_roster_sha256":sha256(INVENTORY.read_bytes()).hexdigest(),"baseline_sha256":sha256(ORACLE.read_bytes()).hexdigest(),
        "viewport":{"width":WIDTH,"height":HEIGHT,"device_scale":1},"summary":summary,
        "verified_ids":sorted(r["url"] for r in results if r["passed"]),"results":results})
    print(json.dumps(summary),flush=True)


if __name__=="__main__":
    main()
