"""Paired Chromium and real Burin polygon raster tests for solid zero-size CSS borders."""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from PIL import Image
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
PALETTE=("#1d67dd","#a02958","#14a040","#b0520f")
CASES={
  "down": (1, (4,4,0,4)),
  "up": (4, (0,4,4,4)),
  "right": (8,(4,0,4,6)),
  "left": (2,(4,6,4,0)),
  "asymmetric": (1,(6,8,0,2)),
  "all-sides": (15,(9,12,6,7)),
  "transparent": (0,(4,4,0,4)),
  "degenerate": (1,(4,0,0,0)),
}

def dom(mask, sides):
    widths=" ".join(f"{v}px" for v in sides)
    colors=" ".join(col if mask & (1<<i) else "transparent" for i,col in enumerate(PALETTE))
    return f"""<!doctype html><body style="background:white">
      <div id="target" style="position:absolute;left:8px;top:8px;width:0;height:0;
             border-style:solid;border-width:{widths};border-color:{colors}"></div>"""

def rgb(x):
    return tuple(bytes.fromhex(x[1:]))

def classify(img):
    box=(8,8,72,72)
    pixels=list(img.convert("RGB").crop(box).getdata())
    return pixels,tuple(pixels.count(rgb(c)) for c in PALETTE)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for flag in ("chromium","inkscape","mesh","output"): p.add_argument("--"+flag,type=lambda s:Path(s).resolve(),required=True)
    a=p.parse_args()
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==PIN
    rows=[]
    with sync_playwright() as pw, TemporaryDirectory(prefix="point-border-") as tmp:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
             args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        ctx=browser.new_context(viewport={"width":80,"height":80},offline=True,service_workers="block",java_script_enabled=False)
        page=ctx.new_page()
        for name,(mask,sides) in CASES.items():
            page.set_content(dom(mask,sides))
            info=page.locator("#target").evaluate("e=>{const r=e.getBoundingClientRect();return [r.width,r.height]}")
            assert info==[sides[1]+sides[3],sides[0]+sides[2]],(name,info)
            reference=Image.open(BytesIO(page.screenshot())).convert("RGB")
            svg=subprocess.check_output([str(a.mesh),str(mask),*map(str,sides)],timeout=10)
            s=Path(tmp)/"test.svg"; q=s.with_suffix(".png")
            s.write_bytes(svg)
            subprocess.run([str(a.inkscape),str(s),"--export-filename="+str(q)],check=True,timeout=15,capture_output=True)
            candidate=Image.open(q).convert("RGB")
            rp,rc=classify(reference)
            np,nc=classify(candidate)
            palette=set(map(rgb,PALETTE))|{(255,255,255)}
            solid_mismatch=[i for i,(r,n) in enumerate(zip(rp,np)) if r in palette and n in palette and r!=n]
            assert not solid_mismatch,(name,solid_mismatch)
            if mask and info[0] and info[1]:
                assert all(rc[i] and nc[i] for i in range(4) if mask&(1<<i)),(name,rc,nc)
            else:
                assert not any(rc) and not any(nc),(name,rc,nc)
            rows.append({"id":name,"size_reference":info,"chromium_solid_pixels":rc,"burin_solid_pixels":nc,
                 "solid_mismatches":len(solid_mismatch),"all_pixel_differences":sum(r!=n for r,n in zip(rp,np)),
                 "svg_sha256":hashlib.sha256(svg).hexdigest()})
        ctx.close()
        browser.close()
    a.output.write_text(json.dumps({"scope":"CSS fixed-origin solid zero-size borders compared with actual Burin polygon SVG through an isolated Zig probe. Not CSS parsing, pseudo-element placement, button hit, or exact edge antialiasing.",
        "chromium_sha256":PIN,"zig_probe_sha256":hashlib.sha256(a.mesh.read_bytes()).hexdigest(),"results":rows}, indent=2)+"\n")
    print(f"{len(rows)} point-border cases, no solid interior mismatch.")
if __name__=="__main__": main()
