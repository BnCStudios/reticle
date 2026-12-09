"""Release CLI contract for isolated opacity, borders, draw order and exact guardrails."""
from collections import Counter
from hashlib import sha256
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET
from PIL import Image

SVG="{http://www.w3.org/2000/svg}"
BASE="body{margin:0;background:#fff}div{display:block;margin:0;padding:0} .leaf{width:80px;height:60px}"
PAINT=(".leaf{background:#f00;border-top:8px solid #00f;border-bottom:6px solid #0f0;"
       "border-left:5px solid #000;border-right:7px solid transparent;opacity:.5}")
def page(css,markup):
    return f"<!doctype html><style>{BASE}{css}</style><body>{markup}</body>".encode()
def items(doc,tag):
    return list(doc.iter(SVG+tag))
def material(doc,kind):
    return [n for n in doc.iter() if n.attrib.get("data-kind")==kind]
def close(pixel, want):
    assert len(pixel)==len(want) and all(abs(a-b)<=1 for a,b in zip(pixel,want)),(pixel,want)
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for k in ("native","rasterizer","output"):
        p.add_argument("--"+k,type=Path,required=True)
    a=p.parse_args()
    cmd=[str(a.native.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport","240","210"]
    rows=[]
    def native(name, css, markup='<div class="leaf"></div>', bad=False):
        raw=page(css,markup)
        r=subprocess.run(cmd,input=raw,capture_output=True,timeout=6)
        if bad:
            assert r.returncode!=0 and not r.stdout, (name,r.stdout,r.stderr)
            rows.append({"case":name,"status":"atomic_refusal","diagnostic":r.stderr.decode().splitlines()[-1]})
            return
        assert r.returncode==0,(name,r.stderr)
        frame=json.loads(r.stdout)
        doc=ET.fromstring(frame["svg"])
        rows.append({"case":name,"status":"native_commit","svg_sha256":sha256(frame["svg"].encode()).hexdigest()})
        return frame,doc
    f,doc=native("single-isolated-opacity-contains-all-visible-sides-and-fill", PAINT)
    groups=material(doc,"isolated-opacity")
    assert len(groups)==1,ET.tostring(doc)
    assert float(groups[0].attrib["opacity"])==.5
    assert len(material(groups[0],"border-side"))==3 and any(e.attrib.get("fill")=="#ff0000" for e in items(groups[0],"rect"))
    assert not f["actions"]
    with TemporaryDirectory(prefix="native-group-check-") as tmp:
        src=Path(tmp)/"raw.svg"; out=Path(tmp)/"view.png"
        src.write_text(f["svg"])
        subprocess.run([a.rasterizer,src,"--export-filename",out],check=True,capture_output=True,timeout=8)
        im=Image.open(out).convert("RGB")
        probes={"top-overlap":((34,3),(127,127,255)),
                "content":((34,30),(255,127,127)),
                "left":((2,20),(127,127,127)),
                "transparent-side":((90,25),(255,127,127)),
                "bottom":((34,71),(127,255,127)),
                "uncovered-canvas":((100,5),(255,255,255))}
        for name,(xy,want) in probes.items():
            got=im.getpixel(xy);close(got,want)
            rows.append({"case":name,"status":"source_over_pixel","xy":xy,"actual":got,"expected":want})
    _,doc=native("per-side-visual-paths-not-one-uniform-border",
                 ".leaf{border:4px solid #ff0000;border-top:9px solid #0033aa;border-right:7px solid #008844}")
    assert Counter(x.attrib["fill"] for x in material(doc,"border-side"))=={"#ff0000":2,"#0033aa":1,"#008844":1}
    _,doc=native("root-line-border-currentcolor",
                 "hr{display:block;margin:0;border:0;color:#345678;border-top:3px solid}", "<hr>")
    assert [x.attrib["fill"] for x in material(doc,"border-side")]==["#345678"]
    _,doc=native("group-ends-before-following-opaque-sibling",PAINT+".neighbor{width:80px;height:20px;background:#223344}",
                 '<div class=leaf></div><div class=neighbor></div>')
    group=material(doc,"isolated-opacity")[0]
    assert not any(x.attrib.get("fill")=="#223344" for x in items(group,"rect"))
    assert any(x.attrib.get("fill")=="#223344" for x in items(doc,"rect"))
    _,doc=native("scope-separates-prototype-glyph-from-opacity-leaf",
                 PAINT+'.text{line-height:18px}', '<div class=text>Plain</div><div class=leaf></div>')
    assert material(doc,"glyph") and not material(material(doc,"isolated-opacity")[0],"glyph")
    native("unsupported-dashed-border-is-not-painted-solid",".leaf{border:4px dashed #123456}",bad=True)
    native("unmodeled-transparent-ancestor-refuses",
           ".parent{opacity:.5}.leaf{background:#f00}", '<div class=parent><div class=leaf></div></div>',bad=True)
    a.output.write_text(json.dumps({"scope":"Owned static leaf compositing and guards",
        "native_sha256":sha256(a.native.read_bytes()).hexdigest(),"cases":rows},indent=2)+"\n")
    print(len(rows),"paint order, opacity, border shape and refusal checks")
if __name__=="__main__":main()
