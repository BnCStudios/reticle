"""Independent full-pixel synthetic controls for CSS used inset values."""
import argparse, hashlib, importlib.util, json
from pathlib import Path
from tempfile import TemporaryDirectory
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("previous_proof",HERE.parent/"goal-css50/signed-margin-replay.py")
proof=importlib.util.module_from_spec(spec)
spec.loader.exec_module(proof)
w=proof.w

CASES={
 "relative-four-axis": ("body{height:100px}","#x{position:relative;inset:calc(50% - 35px) auto auto calc(25% + 12px)}",""),
 "absolute-containing-block": ("body{height:220px}","#p{position:relative;height:100px;width:140px;border:4px solid blue;padding:5px}#x{position:absolute;left:calc(50% - 30px);top:calc(30% - 9px)}","nested"),
 "empty-parent-static-block-start": ("body{height:220px}","#p{position:relative;height:100px;width:140px;border:4px solid blue;padding:5px}#x{position:absolute;left:calc(50% - 30px)}","nested"),
 "computed-local-font-rem-vh": ("html{font-size:10px}body{height:220px}","#x{font-size:20px;position:relative;left:calc(0.5em + 1rem + 10%);top:calc(3vh - 1rem)}",""),
 "custom-offset": ("body{height:200px}","#x{--offset:calc(25% - 16px);position:relative;left:var(--offset)}",""),
 "unpositioned-no-effect": ("body{height:200px}","#x{left:calc(50% + 20px);top:calc(50% + 20px)}",""),
}

def main():
 p=argparse.ArgumentParser(description=__doc__)
 for k in ("native","chromium","rasterizer","output"):
    p.add_argument("--"+k,type=Path,required=True)
 a=p.parse_args()
 for k in ("native","chromium","rasterizer"): setattr(a,k,getattr(a,k).resolve(strict=True))
 dig=lambda f:hashlib.sha256(f.read_bytes()).hexdigest()
 chrome=dig(a.chromium)
 assert chrome==proof.h.CHROME_SHA
 server, worker, pages=w.serve()
 rows=[]
 try:
    with TemporaryDirectory(prefix="calc-inset-pixel-") as tmp:
        t=Path(tmp)
        for key,(sheet,config,mode) in CASES.items():
            markup='<div id="x"></div>'
            if mode=="nested": markup='<div id="p">'+markup+'</div>'
            raw=(f'<!doctype html><html><head><style>body{{margin:0 40px;width:200px}}#x{{width:30px;height:20px;background:green}}{sheet}{config}</style></head><body>{markup}<div style="width:20px;height:8px;background:red"></div></body></html>').encode()
            route=f"/{key}.html"
            pages[route]=raw
            c=w.chrome_pixels(a.chromium,f"http://127.0.0.1:{server.server_port}"+route,t,key)
            n=w.zig_pixels(a.native,a.rasterizer,raw,t,key,native_args=proof.FLAGS)
            rows.append({"id":key,"status":proof.visible_pair([c,n]),"sha256":hashlib.sha256(raw).hexdigest()})
 finally:
    server.shutdown();server.server_close();worker.join()
 a.output.write_text(json.dumps(dict(scope="authored controls, not WPT",native_sha256=dig(a.native),chromium_sha256=chrome,rows=rows),indent=2)+"\n")
 print({r["id"]:r["status"]["status"] for r in rows},flush=True)
 return int(any(r["status"]["status"]!="pass" for r in rows))

if __name__=="__main__":raise SystemExit(main())
