"""Independent physical CSS length pixel trials; not official WPT score."""
from __future__ import annotations
import argparse, importlib.util,json
from pathlib import Path
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("v52_raster",next(p for p in HERE.parents if (p/"zig-browser-compliance-v5").is_dir()) / "zig-browser-compliance-v5/standards/goal-css52/layout-replay.py")
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
p=argparse.ArgumentParser(description=__doc__);p.add_argument("--candidate",type=Path,required=True);p.add_argument("--output",type=Path,required=True)
o=p.parse_args();native=o.candidate.resolve(strict=True);digest=a.digest(native)
# Authored controls are not official WPT credits.
cases = {
 "inch_block": ("body{margin:0}div{background:green;width:1in;height:.5in}", "<div></div>"),
 "cm_mm_width": ("body{margin:0}div{background:green;width:2.54cm;height:25.4mm}", "<div></div>"),
 "quarter_mm_points": ("body{margin:0}div{background:green;width:101.6Q;height:36pt}", "<div></div>"),
 "picas_and_variable": ("body{margin:0}div{--wide:6pc;width:var(--wide);height:3pc;background:green}", "<div></div>"),
 "physical_border_padding": ("body{margin:0}div{width:.5in;height:.5in;border:12pt solid red;padding:1pc;background:green}", "<div></div>"),
 "physical_min_max_width": ("body{margin:0}div{width:10px;min-width:6pc;max-width:2.54cm;height:48px;background:green}", "<div></div>"),
 "signed_relative_position": ("body{margin:0}div{width:4pc;height:12pt;margin-left:.5in;position:relative;left:-.25in;top:12pt;background:green}", "<div></div>"),
 "wrapped_chrome_equivalence": ("body{margin:0}section{padding:1pc;border:3pt solid blue;width:2in}div{margin-left:auto;margin-right:auto;width:2.54cm;height:36pt;background:green}", "<section><div></div></section>"),
}

rows=[]
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright
server,worker,pages=a.wpt.serve();origin=f"http://127.0.0.1:{server.server_port}"
try:
 with sync_playwright() as p,TemporaryDirectory(prefix="v53-units-") as d:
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
