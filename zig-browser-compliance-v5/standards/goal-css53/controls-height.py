"""Authored independent Chromium/native pixel trials; not WPT score."""
from __future__ import annotations
import argparse, importlib.util,json
from pathlib import Path
HERE=Path(__file__).resolve().parent
ROOT=next(p for p in HERE.parents if (p/"zig-browser-compliance-v5").is_dir())
spec=importlib.util.spec_from_file_location("v52_raster",ROOT/"zig-browser-compliance-v5/standards/goal-css52/layout-replay.py")
a=importlib.util.module_from_spec(spec);spec.loader.exec_module(a)
p=argparse.ArgumentParser(description=__doc__);p.add_argument("--candidate",type=Path,required=True);p.add_argument("--output",type=Path,required=True)
o=p.parse_args();native=o.candidate.resolve(strict=True);digest=a.digest(native)
def page(css, markup):
    return ("body{margin:0} .mark{height:10px;width:75px;background:purple}" + css, markup + "<div class=mark></div>")

cases={
 "clamped_definite_percent_basis":page(
  "#p{width:120px;background:green;height:80px;min-height:100px;max-height:90px}"
  "#c{height:50%;width:90px;background:blue}", "<div id=p><div id=c></div></div>"),
 "box_sizing_content_basis":page(
  "#p{width:140px;background:green;height:80px;box-sizing:border-box;padding:8px;border:2px solid black}"
  "#c{height:50%;width:80px;background:lime}", "<div id=p><div id=c></div></div>"),
 "nested_percentage_constraints":page(
  "#p{width:140px;background:green;height:100px;padding:8px}"
  "#c{height:55%;min-height:60%;max-height:30%;width:80px;background:lime}", "<div id=p><div id=c></div></div>"),
 "indefinite_percent_min_only_parent":page(
  "#p{width:140px;background:green;min-height:100px;padding:8px}"
  "#c{height:50%;min-height:40%;max-height:60%;width:80px;background:lime}", "<div id=p><div id=c></div></div>"),
 "indefinite_body_height_percent":page(
  "body{height:50%;min-height:50%;max-height:50%;background:yellow}#p{height:10px;width:100px;background:green}",
  "<div id=p></div>"),
 "fixed_body_height_basis":page(
  "body{height:100px;min-height:120px;border:0;padding:8px;box-sizing:border-box}"
  "#p{height:50%;background:green;width:100px}", "<div id=p></div>"),
 "minimum_breaks_empty_margin_chain":page(
  "#a{height:8px;margin-bottom:6px;background:green}"
  "#e{height:0;min-height:2px;margin:10px 0 14px;background:yellow}"
  ".mark{margin-top:4px}",
  "<div id=a></div><div id=e></div>"),
 "zero_minimum_retains_empty_margin_chain":page(
  "#a{height:8px;margin-bottom:6px;background:green}"
  "#e{height:0;min-height:0;margin:10px 0 14px;background:yellow}"
  ".mark{margin-top:4px}",
  "<div id=a></div><div id=e></div>"),
 "max_height_clamps_definite_and_no_overflow":page(
  "#p{width:100px;height:100px;max-height:50px;background:green;border:4px solid black}"
  "#c{height:60%;width:80px;background:yellow}", "<div id=p><div id=c></div></div>"),
 "binding_minimum_traps_child_bottom_margin":page(
  "#p{width:100px;min-height:100px;background:green}"
  "#c{height:30px;margin-bottom:550px;width:80px;background:yellow}",
  "<div id=p><div id=c></div></div>"),
 "nonbinding_minimum_propagates_child_margin":page(
  "#p{width:100px;min-height:5px;background:green;margin-bottom:-6px}"
  "#c{height:30px;margin-bottom:50px;width:80px;background:yellow}"
  ".mark{margin-top:12px}",
  "<div id=p>\n  <div id=c></div>\n</div>"),
 "max_zero_overrides_positive_preferred_height":page(
  "#a{height:8px;margin-bottom:6px;background:green}"
  "#e{height:10px;max-height:0;margin:10px 0 14px;background:yellow}"
  ".mark{margin-top:4px}",
  "<div id=a></div><div id=e></div>"),
 "saturates_border_box_height_below_decorations":page(
  "#p{width:100px;height:2px;box-sizing:border-box;background:green;border:4px solid black;padding:3px}",
  "<div id=p></div>"),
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
