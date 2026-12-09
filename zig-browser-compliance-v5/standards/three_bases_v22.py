import argparse, hashlib, json
from pathlib import Path
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
p.add_argument("chromium",type=Path)
p.add_argument("fixture",type=Path)
p.add_argument("output",type=Path)
a=p.parse_args()
raw=a.fixture.read_bytes()
digest=hashlib.sha256(a.chromium.read_bytes()).hexdigest()
assert digest=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
                        args=["--disable-background-networking","--disable-sync"])
    rows=[]
    for w in (639,640,1279,1280):
        page=b.new_page(viewport={"width":w,"height":240},offline=True)
        page.set_content(raw.decode())
        rows.append(page.evaluate("""() => {
          const nodes=[document.documentElement,document.body,document.querySelector("button")];
          const styles=nodes.map(e=>getComputedStyle(e)); const r=nodes[2].getBoundingClientRect();
          return {viewport:innerWidth,font_sizes:styles.map(s=>s.fontSize),size:[r.width,r.height],
                  x:r.x,y:r.y,background:styles[2].backgroundColor,match:matchMedia("(min-width:40em)").matches};
        }"""))
        page.close()
    b.close()
assert all(r["font_sizes"]==["32px","24px","36px"] and r["size"]==[72,64] for r in rows)
assert [r["match"] for r in rows]==[False,True,True,True]
a.output.write_text(json.dumps({"chromium_sha256":digest,"fixture_sha256":hashlib.sha256(raw).hexdigest(),"views":rows},indent=2)+"\n")
