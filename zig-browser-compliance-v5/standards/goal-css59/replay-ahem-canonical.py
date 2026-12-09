#!/usr/bin/env python3
"""One exact upstream CSS Fonts equality pair plus non-score source and refusal witnesses."""
import argparse,base64,hashlib,importlib.util,json,re,subprocess
from pathlib import Path
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser(description=__doc__)
for k in ("workspace","helper","native","output"):
    p.add_argument("--"+k,required=True,type=Path)
a=p.parse_args()
spec=importlib.util.spec_from_file_location("h",a.helper)
h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
x=h.load_helpers(a.workspace);m=x.m;w=x.wpt
sha=lambda path:hashlib.sha256(path.read_bytes()).hexdigest()
assert sha(m.CHROME)==m.helper.CHROME_SHA
assert sha(Path(x.REGULAR))=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
blobs=w.git_blobs(m.GIT)
pinned_font=(m.SOURCE/x.AHEM_TTF[1:]).read_bytes()
for route,(blob,expected,_) in x.AHEM_PINS.items():
    data=(m.SOURCE/route[1:]).read_bytes()
    assert m.sha(data)==expected
    assert hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()==blob
doc="css/css-fonts/cluster-matching-canonical-equivalence-001.html"
ref="css/css-fonts/cluster-matching-canonical-equivalence-001-ref.html"
flags=("--certify-static","--standards-body-flow","--recover-static-html",*x.AHEM_FLAGS)
blob=lambda name:w.verified_bytes(m.SOURCE/name,blobs[name])
raw_t,raw_r=blob(doc),blob(ref)
assert (b'href="cluster-matching-canonical-equivalence-001-ref.html"' in raw_t and
        all(b'href="/fonts/ahem.css"' in raw for raw in (raw_t,raw_r)))
row=dict(url="/"+doc,test=doc,reference=ref,operator="==",test_mime="text/html",reference_mime="text/html",test_ahem=True,reference_ahem=True,metadata={},
         test_sha256=m.sha(raw_t),reference_sha256=m.sha(raw_r),test_blob=blobs[doc][1],reference_blob=blobs[ref][1])
binary=sha(a.native)
def snapshot(raw,profile):
    return subprocess.run([str(a.native),"snapshot","--viewport",str(w.WIDTH),str(w.HEIGHT),*profile],input=raw,capture_output=True,timeout=10)
def stock_font(raw):
    q=snapshot(raw,flags)
    assert q.returncode==0,q.stderr
    result=json.loads(q.stdout)
    outlines=re.findall(r'<use\b[^>]*href="#n[tu]3-([0-9]+)"',result["svg"])
    assert len(outlines)==10 and result["certificate"]["scope"].endswith("/trusted-typography")
    return result["typography"],outlines
witnesses={"test":stock_font(raw_t),"reference":stock_font(raw_r)}
row["native_typography"]={s:d[0] for s,d in witnesses.items()}
assert row["native_typography"]["test"]=="trusted-ahem-canonical-cluster-unhinted/1"
assert row["native_typography"]["reference"]!="trusted-ahem-canonical-cluster-unhinted/1"
with TemporaryDirectory() as path:
    images=[w.zig_pixels(a.native,m.RASTER,raw,Path(path),side,native_args=flags) for side,raw in (("test",raw_t),("reference",raw_r))]
row["native"]=w.pair_status(*images,"==")
row["native"]["pinned_ahem_outline_by_side"]={s:bool(d[1]) for s,d in witnesses.items()}
row["native"]["pinned_ahem_glyph_ids_by_side"]={s:d[1] for s,d in witnesses.items()}
assert witnesses["test"][1]==witnesses["reference"][1]
real_pixels=w.pixels
try:
    w.pixels=lambda path:h.rgba_pixels(path,w.WIDTH,w.HEIGHT)
    h.replay_chromium(x,[row],lambda r,side:blob(r[side]))
finally:
    w.pixels=real_pixels
assert row["native"]["status"]==row["chromium"]["status"]=="pass"
assert all(row["chromium"]["font_requested_by_side"].values()) and all(row["chromium"]["ahem_stylesheet_requested_by_side"].values())

def authored(text,ahem=True):
    pin='<link rel="stylesheet" href="/fonts/ahem.css">' if ahem else ""
    family="Ahem" if ahem else '"Noto Sans"'
    return ("<!doctype html>"+pin+"<style>body{margin:0}div{font:50px/1 "+family+"}</style><div>"+text+"</div>").encode()

original="a\u0300Z"
# Direct browser selection probe uses the exact Ahem bytes in an owned document,
# never running script from a stock fixture.
with sync_playwright() as pw:
    c=pw.chromium.launch(executable_path=str(m.CHROME),headless=True,chromium_sandbox=True,args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
    page=c.new_page();page.route("**/*",lambda r:r.abort())
    owned=authored(original,False).decode().replace('"Noto Sans"','Ahem')
    page.set_content(owned)
    page.add_style_tag(content="@font-face{font-family:Ahem;src:url(data:font/ttf;base64,"+base64.b64encode(pinned_font).decode()+")}")
    page.evaluate("document.fonts.ready")
    witness=page.evaluate("""() => {
      const element = document.querySelector('div');
      const text = element.firstChild;
      const range = document.createRange();
      range.setStart(text, 0);
      range.setEnd(text, 2);
      const cluster = range.toString();
      const width = range.getBoundingClientRect().width;
      range.setStart(text, 2);
      range.setEnd(text, 3);
      return { textContent:element.textContent, cluster, clusterWidth:width,
               nextGlyph:range.toString(), nextGlyphWidth:range.getBoundingClientRect().width,
               fontReady:document.fonts.check('50px Ahem') };
    }""")
    c.close()
assert witness["textContent"]==original and witness["cluster"]=="a\u0300" and witness["nextGlyph"]=="Z"
assert witness["clusterWidth"]==witness["nextGlyphWidth"]==50 and witness["fontReady"]
guards={}
for kind,raw,profile in [
    ("unmapped-composed-glyph",authored("d\u0307Z"),flags),
    ("multiple-combining-marks",authored("a\u0300\u0301Z"),flags),
    ("variation-selector",authored("a\uFE0FZ"),flags),
    ("unattested-noto-shaping",authored(original,False),("--certify-static","--standards-body-flow","--recover-static-html","--font-regular",x.REGULAR)),
]:
    q=snapshot(raw,profile)
    guards[kind]={"refused_atomically":q.returncode==1 and not q.stdout,"diagnostic":q.stderr.decode().splitlines()[-1]}
assert all(q["refused_atomically"] for q in guards.values())
assert sha(a.native)==binary
a.output.write_text(json.dumps({"wpt_revision":w.REVISION,"chromium_sha256":m.helper.CHROME_SHA,"renderer_sha256":binary,
    "stock_result":row,"new_verified_ids":[row["url"]],"authored_selection_no_score":witness,"authored_guards_no_score":guards},ensure_ascii=False,indent=2)+"\n")
print("Original WPT:",row["native"]["status"],row["chromium"]["status"],"; source witness:",repr(witness["cluster"]),"; atomic guards:",len(guards))
