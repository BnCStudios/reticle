#!/usr/bin/env python3
"""Closed exact-original WPT CSS import discovery with offline reference routing."""
import argparse
from collections import Counter
import gzip
import hashlib
import html.parser
import json
import re
import subprocess
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from playwright.sync_api import sync_playwright
import replay as proof

REV="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
VIEW=(800,600)
FONTS=("--font-regular","/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
       "--font-bold","/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf")
FONT_PINS=("89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
           "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5")
SPECIAL=re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker|tentative)(?:[./]|$)",re.I)
SRC=re.compile(r'\\|@\s*(?:font-face|namespace|document)\b|(?:url|image|image-set|src|paint)\s*\(',re.I)
CSS_IMPORT=re.compile(r'''@import\s*(?:url\(\s*(?:"([^"\\]*)"|'([^'\\]*)'|([^\s()"'\\]+))\s*\)|"([^"\\]*)"|'([^'\\]*)')''',re.I)
META_REF=re.compile(rb'''rel\s*=\s*["']?(?:mis)?match\b''',re.I)
COMMENT=re.compile(r"/\*.*?\*/",re.S)

class Find(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True);self.styles=[];self.links=[];self.raw_style=False
    def handle_starttag(self,t,attrs):
        a=dict(attrs)
        if len(a)!=len(attrs) or t in {"script","noscript","template","object","embed","base","iframe","iframe","img","input","linkx","portal","video","audio","svg","math","picture"}:
            raise ValueError("nonclosed_markup")
        if any(k.startswith("on") or k in {"src","srcset","srcdoc","action","http-equiv"} for k in a):
            raise ValueError("nonclosed_attribute")
        if "href" in a and t!="link":
            raise ValueError("navigable_markup")
        if t=="link":
            rel=a.get("rel","").lower()
            if rel=="stylesheet":
                if set(a)-{"rel","href","type","media"} or not a.get("href"):raise ValueError("stylesheet_scope")
                self.links.append(a["href"])
            elif rel not in {"author","help","reviewer","match","mismatch","bookmark"}:
                raise ValueError("nonmetadata_link")
        if t=="style":
            self.styles.append("");self.raw_style=True
        if a.get("style"):
            if SRC.search(a["style"]) or "@import" in a["style"]:raise ValueError("inline_resources")
    def handle_endtag(self,t):
        if t=="style":self.raw_style=False
    def handle_data(self,data):
        if self.raw_style:self.styles[-1]+=data
    def handle_pi(self,_):raise ValueError("document_pi")

def import_hrefs(s):
    s=COMMENT.sub(" ",s)
    matches=list(CSS_IMPORT.finditer(s))
    if s.lower().count("@import")!=len(matches):
        raise ValueError("unknown_import_syntax")
    body=CSS_IMPORT.sub(" ",s)
    if SRC.search(body):
        raise ValueError("non_css_import_resource")
    return [next(v for v in m.groups() if v is not None) for m in matches]

def path(base,ref):
    if not re.fullmatch(r"[A-Za-z0-9._/-]+\.css",ref) or ref.startswith("//"):
        raise ValueError("out_of_scope_css_identity")
    u=urlsplit(urljoin("https://wpt.invalid/"+base,ref))
    if u.netloc!="wpt.invalid" or not u.path.startswith("/css/") or SPECIAL.search(u.path):
        raise ValueError("out_of_scope_css_identity")
    return u.path[1:]

def git_sha(body):
    return hashlib.sha1(b"blob "+str(len(body)).encode()+b"\0"+body,usedforsecurity=False).hexdigest()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("wpt","git","chromium","renderer","baseline","prior","out"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    assert proof.sha(a.chromium.read_bytes())==proof.PIN
    proof.OPTIONS=VIEW
    assert tuple(proof.sha(Path(f).read_bytes()) for f in FONTS[1::2])==FONT_PINS
    old=json.loads(a.prior.read_bytes())
    assert old["revision"]==REV and old["denominator"]==40514
    previous=set(old["verified_urls"])
    blobs={}
    for line in subprocess.check_output(["git","-C",str(a.git),"ls-tree","-rz",REV,"css"]).split(b"\0"):
        if not line:continue
        h,n=line.split(b"\t"); mode,t,sha=h.decode().split()
        if mode=="100644" and t=="blob":blobs[n.decode()]=sha
    def pinned(n):
        take=(a.wpt/n)
        if n not in blobs or n+".headers" in blobs or take.is_symlink() or not take.is_file() or take.stat().st_size>200000:
            raise ValueError("not_pinned_static_regular")
        b=take.read_bytes()
        if git_sha(b)!=blobs[n] or b"\0" in b:raise ValueError("source_pin")
        return b
    def closure(n):
        raw=pinned(n)
        parser=Find();parser.feed(raw.decode("utf-8"));parser.close()
        avail={}
        def sheet(p,depth,stack):
            if depth>4 or p in stack:raise ValueError("depth_or_cycle")
            if p in avail:return
            if len(avail)>=8:raise ValueError("resource_count")
            payload=pinned(p)
            avail[p]=payload
            for href in import_hrefs(payload.decode("utf-8")):sheet(path(p,href),depth+1,(*stack,p))
        for href in parser.links: sheet(path(n,href),1,())
        for text in parser.styles:
            for href in import_hrefs(text):sheet(path(n,href),1,())
        return raw, avail
    def native_only(browser,n,raw,avail,binary):
        proof.DOC="/"+n
        if avail:
            return proof.native(binary,proof.environment(raw,{"/"+k:v.decode("utf-8") for k,v in avail.items()}),extra=FONTS)
        opts=["snapshot","--certify-static","--standards-body-flow",("--static-xhtml" if n.endswith((".xht",".xhtml")) else "--recover-static-html"),"--viewport",*map(str,VIEW),*FONTS]
        return subprocess.run([str(binary),*opts],input=raw,capture_output=True,timeout=12),[]
    def chromium_only(browser,n,raw,avail):
        proof.DOC="/"+n
        resources=proof.environment(raw,{"/"+k:v.decode("utf-8") for k,v in avail.items()})
        if n.endswith((".xht",".xhtml")):
            resources[proof.DOC]=("application/xhtml+xml; charset=utf-8",raw)
        return proof.reference(browser,resources)
    def native_row(b,n,raw,avail,binary):
        result,requests=native_only(b,n,raw,avail,binary)
        if result.returncode:
            report={"status":"refused","error":result.stderr.decode("utf-8","replace").splitlines()[-1],
                    "stdout":len(result.stdout),"requests":requests}
            assert len(result.stdout)==0
            return report
        assert all(r=="/"+n or r[1:] in avail for r in requests),requests
        return {"status":"rendered","rgb":proof.render(result)[0],"requests":requests}
    sys=__import__("sys");sys.path.insert(0,str(a.wpt/"tools"))
    import localpaths
    from manifest.sourcefile import SourceFile
    census=Counter()
    measured=[]
    wins=[]
    with sync_playwright() as w:
        b=w.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
                            args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for n,h in sorted(blobs.items()):
            if not n.endswith((".html",".htm")) or SPECIAL.search(n) or "/reference/" in n:
                continue
            try: raw=pinned(n)
            except (OSError,ValueError):continue
            if b"@import" not in raw or not META_REF.search(raw):
                continue
            census["possible_import_documents"]+=1
            try:
                kind,variants=SourceFile(str(a.wpt),n,"/",hash=h,contents=raw).manifest_items()
                if kind!="reftest":continue
                for variant in variants:
                    if variant.url!="/"+n or variant.url in previous or len(variant.references)!=1 or variant.to_json()[-1]:continue
                    other,op=variant.references[0]
                    if not other.startswith("/css/") or "?" in other or "#" in other or not other[1:].endswith((".html",".htm",".xht",".xhtml")):continue
                    ref=other[1:]
                    css1=closure(n)
                    css2=closure(ref)
                    if META_REF.search(css2[0]) or (ref.endswith((".xht",".xhtml")) and css2[1]):continue
                    if not css1[1] and not css2[1]:continue
                    census["closed_import_pairs"]+=1
                    test=native_row(b,n,*css1,a.renderer)
                    rendered=native_row(b,ref,*css2,a.renderer)
                    row={"id":variant.url,"relation":op,"test_blob":h,"reference_blob":blobs[ref],
                        "test_css_blobs":{k:blobs[k] for k in css1[1]},
                        "reference_css_blobs":{k:blobs[k] for k in css2[1]},
                        "native_test":test,"native_reference":rendered}
                    if test["status"]==rendered["status"]=="rendered":
                        lc=chromium_only(b,n,*css1);rc=chromium_only(b,ref,*css2)
                        row["chromium_test"],row["chromium_reference"]=lc,rc
                        cross=test["rgb"]==lc[0][0] and rendered["rgb"]==rc[0][0]
                        # Equality must be exact within each engine. For
                        # mismatch witnesses require cross-engine pixel identity.
                        if (op=="==" or cross) and ((test["rgb"]==rendered["rgb"]) == (op=="==")) and \
                            ((lc[0][0]==rc[0][0]) == (op=="==")) and (lc[0][1]!=lc[0][2] or rc[0][1]!=rc[0][2]):
                            row["verified"]=True;row["cross_engine_exact"]=cross;wins.append(variant.url)

                    measured.append(row)
            except (ValueError,ArithmeticError,UnicodeError,OSError) as error:
                census[type(error).__name__+":"+str(error)[:100]]+=1
        b.close()
    out={"revision":REV,"denominator":40514,"renderer_sha256":proof.sha(a.renderer.read_bytes()),
         "chromium_sha256":proof.PIN,"prior_sha256":proof.sha(a.prior.read_bytes()),
         "new_verified_ids":sorted(set(wins)),"census":census,"rows":measured}
    a.out.write_bytes(gzip.compress((json.dumps(out,sort_keys=True)+"\n").encode(),mtime=0))
    print(census)
    print("Exact new",len(wins),wins)

if __name__=="__main__":main()
