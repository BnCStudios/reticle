"""Fail-closed binding and ordered native paint checks against the actual browser CLI."""
import argparse
from collections import Counter
import json
import re
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from xml.etree import ElementTree as ET
from hashlib import sha256

SVG="{http://www.w3.org/2000/svg}"
BASE='body{margin:0}div{display:block;width:160px;font-family:"Noto Sans";font-size:24px;line-height:34px;margin:0}'
def page(css="",html="<div>Wii</div>"):
    return f'<!doctype html><style>{BASE}{css}</style><body>{html}</body>'.encode()
def paths(source):
    return [x for x in ET.fromstring(source).iter(SVG+"use") if x.attrib.get("data-kind")=="trusted-glyph"]
def rgb(node):
    return node.attrib.get("fill","").lower()
def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("native","regular","bold","output"):
        p.add_argument("--"+n,type=Path,required=True)
    a=p.parse_args()
    cmd=[str(a.native.resolve()),"snapshot","--certify-static","--standards-body-flow","--viewport","300","210"]
    regular=["--font-regular",str(a.regular.resolve())]
    bold=["--font-bold",str(a.bold.resolve())]
    seen=[]
    def check(name,css="",html="<div>Wii</div>",extra=None, want=True, failure=None, face=1, latin=False):
        args=cmd+((regular+bold) if extra is None else extra)
        proc=subprocess.run(args,input=page(css,html),capture_output=True,timeout=8)
        if want:
            assert (proc.returncode,proc.stderr)==(0,b""),(name,proc.stderr)
            frame=json.loads(proc.stdout)
            present=paths(frame["svg"])
            assert present and f'nt{face}-' in present[0].attrib["href"] and all(x.tag!=SVG+"text" for x in ET.fromstring(frame["svg"]).iter()),name
            lane = "trusted-noto-latin-unhinted/1" if latin else "trusted-noto-ascii-unhinted/1"
            assert frame["typography"]==lane, (name, frame["typography"])
            assert bool([x for x in present if x.attrib["href"].startswith(f"#nu{face}-")])==latin, name
            seen.append({"case":name,"status":"native_outline","faces":dict(Counter(x.attrib["href"][3] for x in present)),
                         "svg_sha256":sha256(frame["svg"].encode()).hexdigest()})
            return frame
        assert proc.returncode and not proc.stdout,(name,proc.returncode)
        if failure:
            assert failure.encode() in proc.stderr,(name,proc.stderr)
        seen.append({"case":name,"status":"atomic_refusal","diagnostic":proc.stderr.decode().splitlines()[-1]})
    basic=check("regular-host-bound",extra=regular)
    assert check("pinned-repeat-determinism",extra=regular)==basic
    heavy=check("bold-uses-distinct-outline-face","div{font-weight:700}",face=2)
    assert paths(heavy["svg"])[0].attrib["href"]!="#nt1-87"
    check("missing-bold-does-not-synthesize","div{font-weight:700}",extra=regular,want=False)
    check("registered-family-fallback", 'div{font-family:"Absent","Noto Sans"}')
    check("generic-host-mapping", "div{font-family:system-ui}")
    check("unregistered-monospace-no-substitution", "div{font-family:monospace}",want=False)
    check("unregistered-name-no-substitution", 'div{font-family:"Absent"}',want=False)
    check("fractional-weight-matches-installed-bold", "div{font-weight:545.2}",face=2)
    check("weight-500-matches-installed-regular", "div{font-weight:500}",face=1)
    check("weight-just-above-500-matches-installed-bold", "div{font-weight:500.125}",face=2)
    def locations(frame):
        return [tuple(float(x) for x in re.match(r"translate\(([^ ]+) ([^ )]+)\)", g.attrib["transform"]).groups())
                for g in paths(frame["svg"])]
    wrapped=check("line-wrap-and-ltr-center", "div{width:80px;text-align:center}",html="<div>Wide fits on rows</div>")
    assert len({y for _,y in locations(wrapped)})>=2 and locations(wrapped)[0][0]>0
    layered=check("text-before-subsequent-draw-record",
                 "div{color:#112249}.later{display:block;width:120px;height:18px;background:#a45224}",
                 html='<div>Wii</div><section class=later></section>')
    tree=ET.fromstring(layered["svg"])
    drawn=list(tree.iter())
    assert next(i for i,x in enumerate(drawn) if x.tag==SVG+"use") < next(i for i,x in enumerate(drawn) if rgb(x)=="#a45224")
    proportional=check("letter-advances-not-monospaced",html="<div>WWii</div>")
    x=[p[0] for p in locations(proportional)]
    # Pinned Regular hmtx: W 930, i 258 design units; 1000 UPEM, 24px.
    assert [round((b-a)*64) for a,b in zip(x,x[1:])]==[1428,1428,396], x
    check("registered-latin-outline-and-ascii",html="<div>Accent café</div>",latin=True)
    check("registered-latin-bold-outline-and-ascii","div{font-weight:700}",html="<div>Read Noël</div>",latin=True,face=2)
    check("unsupported-unshaped-combining",html="<div>Accent café</div>",want=False)
    check("unsupported-unshaped-bidi",html="<div>Accent א</div>",want=False)
    check("incorrect-face-role-digest",extra=["--font-regular",str(a.bold.resolve())],want=False,failure="TrustedFontIdentityMismatch")
    check("missing-primary-config",extra=bold,want=False,failure="usage:")
    with TemporaryDirectory(prefix="font-file-negative-") as td:
        the_file=Path(td)/"invalid.ttf"
        the_file.write_bytes(b'not a registered face')
        check("unowned-font-rejected",extra=["--font-regular",str(the_file)],want=False,failure="TrustedFontIdentityMismatch")
    a.output.write_text(json.dumps({"scope":"Native named font capability only; no external resources",
        "native_sha256":sha256(a.native.read_bytes()).hexdigest(),
        "cases":seen},indent=2)+"\n")
    print(len(seen),"trusted page font checks")
if __name__=="__main__":main()
