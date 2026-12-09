"""Authored independent Chromium/native pixel trials; not WPT score."""
from __future__ import annotations
import argparse, importlib.util,json
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("v52_raster",HERE/"layout-replay.py")
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
p=argparse.ArgumentParser(description=__doc__);p.add_argument("--candidate",type=Path,required=True);p.add_argument("--output",type=Path,required=True)
o=p.parse_args();native=o.candidate.resolve(strict=True);digest=a.digest(native)
cases={
 "equal_auto_block_margins":("""
 body{margin:0}
 #p{width:100px;height:20px;margin:0 auto;background:green}
 #m{width:10px;height:5px;background:blue}
 ""","<div id=p></div><div id=m></div>"),
 "one_auto_margin_consumes_residue":("""
 body{margin:0}
 #p{width:100px;height:20px;margin-left:auto;margin-right:20px;background:green}
 #m{width:10px;height:5px;background:blue}
 ""","<div id=p></div><div id=m></div>"),
 "percent_margins_resolve_against_real_body_inline_width":("""
 body{margin:0;width:400px}
 #p{width:60px;height:40px;margin:5% 0 2% 10%;background:green}
 #m{width:10px;height:5px;background:blue}
 ""","<div id=p></div><div id=m></div>"),
 "border_and_padding_bound_nested_geometry":("""
 body{margin:0}
 #p{width:200px;border:2px solid blue;padding:10px;background:green}
 #c{width:80px;height:20px;margin:8px auto 6px;background:red}
 #m{width:10px;height:5px;background:blue}
 ""","<div id=p><div id=c></div></div><div id=m></div>"),
 "nesting_prepares_real_percentage_bases":("""
 body{margin:0}
 #p{width:200px;border:2px solid blue;padding:10px;background:green}
 #c{width:50%;height:16px;margin:5% 0 5% 10%;background:red}
 #m{width:10px;height:5px;background:blue}
 ""","<div id=p><div id=c></div></div><div id=m></div>"),
 "nested_zero_escaping_margins":("""
 body{margin:0}
 #p{width:200px;background:green}
 #c{width:180px;height:15px;background:red}
 #g{width:20px;height:12px;background:blue}
 ""","<div id=p><div id=c><div id=g></div></div></div>"),
}
rows=[]
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright
server,worker,pages=a.wpt.serve();origin=f"http://127.0.0.1:{server.server_port}"
try:
 with sync_playwright() as p,TemporaryDirectory(prefix="v52-authored-") as d:
    browser=p.chromium.launch(executable_path=str(a.CHROME),headless=True,chromium_sandbox=True,
       args=["--disable-background-networking","--disable-sync","--no-default-browser-check","--no-first-run",
             "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
    try:
      for label,(css,markup) in cases.items():
        raw=("<!doctype html><style>"+css+"</style>"+markup).encode()
        assert not a.wpt.safety(raw)
        path="/"+label+".html";pages[path]=raw
        tmp=Path(d)
        nz=a.wpt.zig_pixels(native,a.RASTER,raw,tmp,label,native_args=a.PROFILE)
        ctx=browser.new_context(viewport={"width":a.wpt.WIDTH,"height":a.wpt.HEIGHT},java_script_enabled=False,service_workers="block")
        ctx.route("**/*",lambda r:r.continue_() if r.request.method=="GET" and r.request.url==origin+path else r.abort())
        try:
            page=ctx.new_page();resp=page.goto(origin+path,wait_until="load")
            assert resp is not None and resp.ok and page.url==origin+path
            pic=tmp/(label+"-chromium.png");page.screenshot(path=pic)
            zc=a.wpt.pixels(pic)
        finally:ctx.close()
        row={"id":label,"sha256":a.sha(raw),"outcome":nz if isinstance(nz,dict) else a.wpt.pair_status(nz,zc,"=="),
             "chromium_rgb_sha256":a.sha(zc[0])}
        rows.append(row)
    finally:browser.close()
finally:server.shutdown();server.server_close();worker.join()
assert a.digest(native)==digest
a.wpt.write_json(o.output,{"candidate_sha256":digest,"chromium_sha256":a.digest(a.CHROME),"profile":a.PROFILE,"non_score_controls":rows})
print([(r["id"],r["outcome"]["status"],r["outcome"].get("different_pixels",r["outcome"].get("error"))) for r in rows])
