"""Direct-vs-batched Inkscape RGB equivalence, production fixture bytes untouched."""
from pathlib import Path
import sys,json,importlib.util
from hashlib import sha256
from tempfile import TemporaryDirectory
base=Path(__file__).resolve().parent
def module(name):
    s=importlib.util.spec_from_file_location(name,base/(name+".py"))
    m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
c=module("original-census");b=module("batch-raster")
x=c.load_helpers(Path(sys.argv[1]));w=x.wpt;m=x.m;exe=Path(sys.argv[2]);out=Path(sys.argv[3])
cat=json.loads((base/"catalog.json").read_text())["results"]
cases=[
"/css/css-grid/alignment/grid-gutters-001.html",
"/css/CSS2/fonts/font-size-applies-to-016.xht",
"/css/css-sizing/aspect-ratio/block-aspect-ratio-001.html",
"/css/CSS2/backgrounds/background-326.xht",
"/css/CSS2/normal-flow/margin-collapse-min-height-001.html",
"/css/css-color/hex-001.html",
]
seen={r["url"]:r for r in cat}
fixed=("--certify-static","--standards-body-flow")
requests=[];svg=[]
for ident in cases:
    r=seen[ident]
    for s in ("test","reference"):
        raw=(m.SOURCE/r[s]).read_bytes();assert m.sha(raw)==r[s+"_sha256"]
        flags=fixed+(("--static-xhtml",) if r[s+"_mime"]=="application/xhtml+xml" else ("--recover-static-html",))
        if r[s+"_ahem"]:flags+=x.AHEM_FLAGS
        args=(ident,s,raw,flags);requests.append(args);svg.append(b.capture_svg(w,exe,raw,flags))
batched=b.native_batch(w,m.RASTER,base,svg)
result=[]
for args,pixels in zip(requests,batched,strict=True):
    ident,s,raw,flags=args
    with TemporaryDirectory(dir="/tmp",prefix="v56-direct-audit-") as d:
        direct=w.zig_pixels(exe,m.RASTER,raw,Path(d),s,native_args=flags)
    assert direct==pixels, (ident,s)
    assert not isinstance(direct,dict), (ident,s)
    result.append(dict(url=ident,side=s,original_sha256=sha256(raw).hexdigest(),same_rgb_sha256=sha256(pixels[0]).hexdigest()))
w.write_json(out,dict(revision=w.REVISION,native_sha256=m.digest(exe),same_rgb_witnesses=len(result),results=result))
print(f"{len(result)} original PNG RGB witnesses matched byte-for-byte in both Inkscape invocation modes.")
