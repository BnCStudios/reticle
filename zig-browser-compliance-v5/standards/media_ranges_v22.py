"""Pin the media-relative threshold and replay real native style intake."""
import argparse, hashlib, json, subprocess, xml.etree.ElementTree as ET

from wide_css import REVISION, git_blobs, verified_bytes
from pathlib import Path
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
for n in ("chromium","baseline","candidate","output","wpt-git","source"):
    p.add_argument("--"+n,type=Path,required=True)
a=p.parse_args()
sha=lambda x:hashlib.sha256(x.read_bytes()).hexdigest()
assert sha(a.chromium)=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ns="{http://www.w3.org/2000/svg}"
sources=[
    ("em-threshold","min-width:40em",(639,640,641)),
    ("rem-threshold","min-width:40rem",(639,640,641)),
    ("fractional-threshold","min-width:40.03125em",(639,640,641)),
    ("fractional-px","max-width:640.5px",(640,641)),
    ("height-relative","height:15rem",(479,480)),
    ("strict-right","width > 40em",(639,640,641)),
    ("inclusive-left","40rem <= width",(639,640,641)),
    ("interval-up","40em <= width < 41rem",(639,640,655,656)),
    ("interval-down","41rem > width >= 40em",(639,640,655,656)),
    ("range-height","height = 15rem",(479,480)),
    ("boolean-width","width",(640,)),
    ("unitless-zero-range","width > 0",(640,)),
    ("negative-min","min-width: -100px",(640,)),
    ("negative-max","max-width: -100px",(640,)),
    ("malformed-direction","640px <= width > 1px",(640,)),
    ("malformed-operator","width >> 1px",(640,)),
    ("malformed-unitless","width = 12",(640,)),
]
enrollment=[
    ("relative-units-001.html","min-width: 1rem",(60,640)),
    ("relative-units-002.html","min-width: 1em",(60,640)),
    ("mq-negative-range-001.html","min-width: -100px",(640,)),
    ("mq-negative-range-001.html","min-height: -100px",(640,)),
    ("mq-negative-range-002.html","max-width: -100px",(640,)),
    ("mq-negative-range-002.html","max-height: -100px",(640,)),
    ("at-custom-media-basic.html","width > 0px",(640,)),
]
blobs=git_blobs(a.wpt_git)
pinned={}
for file,condition,widths in enrollment:
    path="css/mediaqueries/"+file
    raw=verified_bytes(a.source/path,blobs[path])
    assert f"({condition})".encode() in raw
    label="derived-"+file.removesuffix(".html")+"-"+condition.split(":")[0]
    pinned[label]={"path":path,"sha256":hashlib.sha256(raw).hexdigest(),"condition":condition}
    sources.append((label,condition,widths))
rows=[]
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
                        args=["--disable-background-networking","--disable-sync"])
    for label,condition,widths in sources:
        for w in widths:
            h = w//2 if label in ("height-relative","range-height") else 240
            page=b.new_page(viewport={"width":w,"height":h},offline=True)
            # Same stylesheet bytes. Chromium-only font-size modifier is
            # a separate DOM operation and not used in native fixtures.
            fixture=f'''<!doctype html><style>button{{background-color:#112244}}
            @media ({condition}){{button{{background-color:#008000}}}}</style><button>Ok</button>'''
            page.set_content(fixture)
            ref=page.evaluate(r"""condition=>{
              document.documentElement.style.fontSize="32px";
              const css=getComputedStyle(document.querySelector("button"));
              const channels=[...css.backgroundColor.matchAll(/\d+/g)].slice(0,3).map(
                 ([n])=>Number(n).toString(16).padStart(2,"0"));
              const query=matchMedia("("+condition+")");
              return {color:"#"+channels.join(""),active:query.matches,serialization:query.media};
            }""", condition)
            page.close()
            states=[]
            for exe in (a.baseline,a.candidate):
                r=subprocess.run([exe.resolve(),"snapshot","--viewport",str(w),str(h)],
                     input=fixture.encode(),capture_output=True,timeout=10)
                if r.returncode==0:
                    f=json.loads(r.stdout); action,=f["actions"]
                    tree=ET.fromstring(f["svg"])
                    rects=[e.get("fill") for e in tree.findall(ns+"rect")
                        if all(float(e.get(k,"nan"))==action["rect"][k] for k in ("x","y","width","height"))]
                    color,=rects
                    states.append(color)
                else:
                    assert r.returncode==1 and not r.stdout and b"UnsupportedMedia" in r.stderr
                    states.append("UnsupportedMedia")
            expected = "UnsupportedMedia" if label.startswith("malformed-") else ref["color"]
            chromium_expected = (not ref["active"] and ref["color"] == "#112244") if label.startswith("malformed-") else ref["color"] == ("#008000" if ref["active"] else "#112244")
            matched = states == ["UnsupportedMedia",expected] and chromium_expected
            rows.append({"case":label,"condition":condition,"viewport":[w,h],"fixture_sha256":hashlib.sha256(fixture.encode()).hexdigest(),
                         "chromium":ref,"before":states[0],"after":states[1],"match":matched,
                         "enrollment":pinned.get(label)})
    b.close()
a.output.write_text(json.dumps({"pinned_wpt":REVISION,"chromium_sha256":sha(a.chromium),"baseline_sha256":sha(a.baseline),
                                "native_sha256":sha(a.candidate),"rows":rows},indent=2)+"\n")
failed = [r for r in rows if not r["match"]]
assert not failed,failed
print(sum(r["after"]!="UnsupportedMedia" for r in rows),"paint comparisons matched;",sum(r["after"]=="UnsupportedMedia" for r in rows),"unsupported-syntax checks")
