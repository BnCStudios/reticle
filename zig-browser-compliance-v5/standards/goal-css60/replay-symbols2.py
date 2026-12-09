#!/usr/bin/env python3
"""Restore exact pinned Symbols 2 fallback evidence from unchanged WPT fixture bytes."""
import argparse,concurrent.futures,gzip,hashlib,importlib.util,json,re,subprocess,unicodedata as u
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory
from fontTools.ttLib import TTFont
p=argparse.ArgumentParser(description=__doc__)
for k in ("workspace","helper","native","font","output","prior"):
    p.add_argument("--"+k,required=True,type=Path)
a=p.parse_args()
spec=importlib.util.spec_from_file_location("h",a.helper)
h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
x=h.load_helpers(a.workspace);m=x.m;w=x.wpt
sha=lambda path:hashlib.sha256(path.read_bytes()).hexdigest()
assert sha(a.font)=="876598db5f1e3bef2bc77c4d94c5b0d5d2c1620be4878a06f18fb5434e331688"
assert m.digest(Path(x.REGULAR))=="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
assert sha(m.CHROME)==m.helper.CHROME_SHA and u.unidata_version=="15.0.0"
primary=TTFont(x.REGULAR).getBestCmap();symbols_font=TTFont(a.font);symbols= symbols_font.getBestCmap();blobs=w.git_blobs(m.GIT)
flags=("--certify-static","--standards-body-flow","--static-xhtml","--font-regular",x.REGULAR)
winners=[]; rows=[]
for stock in sorted((m.SOURCE/"css/CSS2/selectors").glob("first-letter-punctuation-[0-9][0-9][0-9].xht")):
    t=str(stock.relative_to(m.SOURCE));raw=w.verified_bytes(stock,blobs[t])
    match=re.search(rb"<div>&#x([0-9A-Fa-f]+);T",raw)
    if not match:continue
    point=int(match[1],16);ch=chr(point)
    if point in primary or point not in symbols or not (0x2769 <= point <= 0x2775 and point % 2) or not u.category(ch).startswith("P") or u.bidirectional(ch) not in {"L","ON","CS","ET"}:continue
    ref=h.inspect_xhtml(raw,w,m.helper.safe_css_comments)
    assert len(ref)==1 and ref[0][0]=="match"
    r=str((Path(t).parent/ref[0][1]));assert r in blobs
    rr=w.verified_bytes(m.SOURCE/r,blobs[r]);assert h.inspect_xhtml(rr,w,m.helper.safe_css_comments)==[]
    rows.append(dict(url="/"+t,test=t,reference=r,operator="==",test_mime="application/xhtml+xml",reference_mime="application/xhtml+xml",test_ahem=False,reference_ahem=False,
        test_sha256=m.sha(raw),reference_sha256=m.sha(rr),test_blob=blobs[t][1],reference_blob=blobs[r][1],scalar=f"U+{point:04X}",glyph_id=symbols_font.getGlyphID(symbols[point])))
assert len(rows)==7,(len(rows),[r["url"] for r in rows])
def original(r,side):
    raw=w.verified_bytes(m.SOURCE/r[side],blobs[r[side]])
    assert blobs[r[side]][1]==r[side+"_blob"] and m.sha(raw)==r[side+"_sha256"]
    return raw
def run(raw,args):
    q=subprocess.run([str(a.native),"snapshot","--viewport",str(w.WIDTH),str(w.HEIGHT),*args],input=raw,capture_output=True,timeout=8)
    if q.returncode==1 and not q.stdout:return {"state":"refused_atomically","reason":q.stderr.decode().splitlines()[0]}
    assert q.returncode==0 and q.stdout
    frame=json.loads(q.stdout)
    return {"state":"drawn","typography":frame["typography"],"fallback_outline_ids":[int(i) for i in re.findall(r'href="#nu5-(\d+)"',frame["svg"])]}
def probe(r):
    profiles=flags+("--font-punctuation-fallback",str(a.font))
    records={side:original(r,side) for side in ("test","reference")}
    r["without_fallback"]={side:run(raw,flags) for side,raw in records.items()}
    r["with_fallback"]={side:run(raw,profiles) for side,raw in records.items()}
    assert all(q["state"]=="refused_atomically" for q in r["without_fallback"].values())
    assert all(q.get("typography")=="trusted-noto-symbols2-punctuation-fallback-unhinted/1" for q in r["with_fallback"].values())
    assert all(q["fallback_outline_ids"]==[r["glyph_id"]]*2 for q in r["with_fallback"].values())
    with TemporaryDirectory() as td:
        images=[w.zig_pixels(a.native,m.RASTER,records[side],Path(td),side,native_args=profiles) for side in ("test","reference")]
    r["native"]=w.pair_status(*images,"==")
    assert r["native"]["status"]=="pass"
    return r
binary=sha(a.native)
with concurrent.futures.ThreadPoolExecutor(2) as pool: rows=list(pool.map(probe,rows))
h.replay_chromium(x,rows,original)
prior=json.loads(a.prior.read_bytes())
assert prior["revision"]==w.REVISION and prior["verified"]==len(prior["verified_urls"])
passed=sorted(r["url"] for r in rows if r["chromium"]["status"]=="pass")
assert not set(passed)&set(prior["verified_urls"]) and sha(a.native)==binary
payload=dict(wpt_revision=w.REVISION,chromium_sha256=m.helper.CHROME_SHA,renderer_sha256=binary,symbols2_sha256=sha(a.font),prior_ledger_sha256=sha(a.prior),new_verified_ids=passed,results=rows)
a.output.write_bytes(gzip.compress((json.dumps(payload,indent=2)+"\n").encode(),mtime=0))
print("both engines",len(passed),"of",len(rows),"originals", "renderer",binary)
