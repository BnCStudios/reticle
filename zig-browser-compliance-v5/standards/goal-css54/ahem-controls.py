"""Exercise one real host-owned Ahem registration; no released WPT score."""
import argparse
import json
import importlib.util
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

ROOT=next(p for p in Path(__file__).resolve().parents if (p/"zig-browser-compliance-v5").is_dir())
S=importlib.util.spec_from_file_location("xhtml_ahem",Path(__file__).with_name("xhtml-static.py"))
h=importlib.util.module_from_spec(S);S.loader.exec_module(h)
w=h.wpt
LINK='<link rel="stylesheet" href="/fonts/ahem.css"/>'
def doc(css,markup,link=LINK):
    return ('<html xmlns="http://www.w3.org/1999/xhtml"><head>'+link+
            '<style><![CDATA[body{margin:0}'+css+']]></style></head><body>'+markup+'</body></html>').encode()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--candidate",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    args=p.parse_args()
    b=args.candidate.resolve(strict=True)
    digest=h.m.digest(b)
    success=doc("#x{width:120px;height:60px;font:20px/1 Ahem;color:green}",'<div id="x">X X</div>')
    # Equal frame with the two original real glyph positions represented
    # through independently computed 20-pixel authored squares.
    equivalent=doc(".box{width:20px;height:20px;background:green} #b{position:absolute;left:40px;top:0}",'<div class="box"/><div id="b" class="box"/>')
    profile=h.PROFILE+("--static-xhtml",)+h.AHEM_FLAGS
    flags=[str(b),"snapshot","--viewport","800","600",*profile]
    with TemporaryDirectory(prefix="ahem-controls-") as td:
        t=Path(td)
        left=w.zig_pixels(b,h.m.RASTER,success,t,"font",native_args=profile)
        right=w.zig_pixels(b,h.m.RASTER,equivalent,t,"boxes",native_args=profile)
        assert not isinstance(left,dict) and not isinstance(right,dict), (left,right)
        native=w.pair_status(left,right,"==")
        report={"native":native,"native_sha256":digest,"chromium_sha256":h.m.helper.CHROME_SHA,
                "native_exact_real_font":True,"authored_control_not_counted":True}
        denied={}
        corrupt=t/"modified.css";corrupt.write_bytes((h.m.SOURCE/h.AHEM_CSS[1:]).read_bytes()+b" ")
        broken=list(flags);broken[broken.index("--wpt-ahem-css")+1]=str(corrupt)
        for ident,cmd,raw in [
            ("no_authored_link",flags,doc("div{font:20px Ahem;width:120px}","<div>X</div>",link="")),
            ("different_origin",flags,doc("div{font:20px Ahem;width:120px}","<div>X</div>",link='<link rel="stylesheet" href="/unsupported.css"/>')),
            ("different_resource_bytes",broken,success),
        ]:
            q=subprocess.run(cmd,input=raw,capture_output=True,timeout=8)
            assert q.returncode!=0 and not q.stdout
            denied[ident]=q.stderr.decode().splitlines()[0]
    assert h.m.digest(b)==digest and native["status"]=="pass"
    report["atomic_refusals"]=denied
    args.output.write_text(json.dumps(report,indent=2)+"\n")
    print(native,denied)
if __name__=="__main__":main()
