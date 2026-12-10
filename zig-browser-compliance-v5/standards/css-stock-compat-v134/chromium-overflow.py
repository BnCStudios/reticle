"""Show unsupported legacy property vs supported scrollport ownership."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
p.add_argument("--chromium",type=Path,required=True)
p.add_argument("--out",type=Path,required=True)
a=p.parse_args()
pin=sha256(a.chromium.read_bytes()).hexdigest()
assert pin=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
base="""<!doctype html><style>
body{margin:0}#before{height:55px;background:#678}
#wrapper{width:180px;height:100px; overflow-x:auto}
table{border-collapse:collapse;min-width:340px}
td{height:30px;border:1px solid #333;background:#9cc}
tr:nth-child(even) td{background:#bff}
#tail{height:110px;background:#aac}
</style><div id=before></div><div id=wrapper><table><tbody>
<tr><td>left</td><td>right</td></tr><tr><td>left</td><td>right</td></tr>
<tr><td>left</td><td>right</td></tr><tr><td>left</td><td>right</td></tr>
<tr><td>left</td><td>right</td></tr></tbody></table></div><div id=tail></div>"""
variants={
    "actual supported overflow":"#wrapper{overflow-x:auto}",
    "with exact unregistered hint":"#wrapper{overflow-x:auto;-webkit-overflow-scrolling:touch}",
    "physically different visible overflow":"#wrapper{overflow:visible;-webkit-overflow-scrolling:touch}",
}
observe="""()=>{
    const w=document.querySelector('#wrapper'), root=document.scrollingElement;
    const s=getComputedStyle(w);
    return {computed:[s.overflowX,s.overflowY], unsupported:s.getPropertyValue('-webkit-overflow-scrolling'),
        supportTouch:CSS.supports('-webkit-overflow-scrolling','touch'),
        root:[root.scrollWidth-root.clientWidth,root.scrollHeight-root.clientHeight],
        port:[w.scrollWidth-w.clientWidth,w.scrollHeight-w.clientHeight],
        rootNow:[scrollX,scrollY],portNow:[w.scrollLeft,w.scrollTop]};
}"""
def capture(page):
    page.wait_for_timeout(120) # compare settled compositor state after each host scroll
    s=page.evaluate(observe)
    with Image.open(BytesIO(page.screenshot())) as im:
        return dict(geometry=s,rgb=sha256(im.convert("RGB").tobytes()).hexdigest())
with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
        args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
    ctx=browser.new_context(viewport={"width":240,"height":180},device_scale_factor=1,offline=True,
        java_script_enabled=False,service_workers="block")
    ctx.route("**/*",lambda r:r.abort())
    results={}
    for label,css in variants.items():
        page=ctx.new_page()
        page.set_content(base.replace("</style>",css+"</style>"))
        page.mouse.move(-18,-18)
        frames=[capture(page)]
        page.evaluate("window.scrollTo({top:45,behavior:'instant'})")
        frames.append(capture(page))
        page.evaluate("document.querySelector('#wrapper').scrollTo({left:500,top:500,behavior:'instant'})")
        frames.append(capture(page))
        assert all(not f["geometry"]["supportTouch"] and f["geometry"]["unsupported"]=="" for f in frames)
        results[label]=frames
        page.close()
    browser.close()
ordinary=results["actual supported overflow"]
hint=results["with exact unregistered hint"]
visible=results["physically different visible overflow"]
assert ordinary==hint,(ordinary,hint)
g=ordinary[-1]["geometry"]
assert g["computed"]==["auto","auto"] and all(g["port"])
assert ordinary[1]["geometry"]["portNow"]==[0,0]
assert ordinary[1]["geometry"]["rootNow"]==g["rootNow"]==[0,45]
assert g["portNow"]==g["port"]
assert visible[-1]["geometry"]["computed"]==["visible","visible"]
assert visible[-1]["geometry"]["portNow"]==[0,0] and visible[0]["geometry"]["root"][0]>0
assert visible[0]["rgb"]!=ordinary[0]["rgb"]
a.out.write_text(json.dumps(dict(chromium_sha256=pin,cases=results),indent=2)+"\n")
