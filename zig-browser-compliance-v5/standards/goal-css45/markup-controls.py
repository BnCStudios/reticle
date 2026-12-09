"""Authored paired witnesses and explicit fail-closed controls for recovered static markup."""
import argparse
import hashlib
import importlib.util
from pathlib import Path
from tempfile import TemporaryDirectory

spec=importlib.util.spec_from_file_location("markup_replay",Path(__file__).with_name("markup-replay.py"))
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
SHEET=b'<style>body{margin:0}p,div{width:48px;height:24px;margin:0;background:rgb(13,56,94)}</style>'
RECOVERY_PROFILE=tuple(m.capture.PROFILE)+("--recover-static-html",)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary",type=Path,required=True)
    p.add_argument("--chromium",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args()
    exe=a.binary.resolve(strict=True)
    chrome=a.chromium.resolve(strict=True)
    assert hashlib.sha256(chrome.read_bytes()).hexdigest()==m.capture.CHROME_PIN
    base=b"<!doctype html>"+SHEET
    cases={
        "implicit-paragraph-closures":(base+b"<p><p>",base+b"<p></p><p></p>","=="),
        "bootstrap-doctype-not-first-byte":(b"<!--license-->\n"+base+b"<div></div>",base+b"<div></div>","=="),
        "stray-unmatched-end-tag":(base+b"</span><div></div>",base+b"<div></div>","=="),
        "optional-close-does-not-erase-real-ink":(base+b"<p><p>",base+b"<p></p>","!="),
        "nonmatching-pixel-relation-must-not-pass":(base+b"<p><p>",base+b"<p></p>","=="),
    }
    rejects={
        "explicit-script-token":base+b"<div></div><script>void 0</script>",
        "forbidden-handler":base+b"<div onclick=foo></div>",
        "nonlocal-stylesheet":base+b"<link rel=stylesheet href='https://invalid.example/x.css'><div></div>",
        "external-src":base+b"<div src='https://invalid.example/x'></div>",
        "meta-refresh":base+b"<meta http-equiv=refresh content='0; url=/elsewhere'><div></div>",
        "quirks-document":SHEET+b"<div></div>",
        "foreign-document-namespace":base+b"<svg></svg>",
        "bad-inline-raw-style-byte-claim":b"<!doctype html><style>div{width:48px;\r\nheight:24px}</style><div></div>",
    }
    from playwright.sync_api import sync_playwright
    server,worker,data=m.serve()
    records={}
    try:
        with TemporaryDirectory(prefix="markup-controls-") as d,sync_playwright() as pw:
            b=pw.chromium.launch(executable_path=str(chrome),headless=True,chromium_sandbox=True,
                    args=["--disable-background-networking","--disable-sync","--no-first-run","--no-default-browser-check",
                          "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
            try:
                tmp=Path(d)
                for name,(test,ref,op) in cases.items():
                    output={"native":{},"strict_baseline":{},"chromium":{}}
                    shots={}
                    for side,fixture in (("test",test),("reference",ref)):
                        key=f"{name}-{side}.html"
                        data["/"+key]=fixture
                        assert not m.safety(fixture)
                        cr=m.capture_chromium(b,server.server_port,key)
                        nat,z=m.intake(exe,fixture,RECOVERY_PROFILE,Path("/usr/bin/inkscape"))
                        strict,_=m.intake(exe,fixture,tuple(m.capture.PROFILE),Path("/usr/bin/inkscape"))
                        output["native"][side]=nat
                        output["strict_baseline"][side]=strict
                        output["chromium"][side]={"rgb_sha256":hashlib.sha256(cr[0]).hexdigest()}
                        shots[side]=(z,cr)
                    output["native_pair"]=m.pair_status(shots["test"][0],shots["reference"][0],op) if all(x[0] is not None for x in shots.values()) else {"status":"unsupported"}
                    output["chromium_pair"]=m.pair_status(shots["test"][1],shots["reference"][1],op)
                    expected="mismatch" if name=="nonmatching-pixel-relation-must-not-pass" else "pass"
                    output["verified"]=output["native_pair"]["status"]==output["chromium_pair"]["status"]==expected
                    output["cross_engine_pixels_match"]={side:bool(n and n[0]==c[0]) for side,(n,c) in shots.items()}
                    records[name]=output
            finally:
                b.close()
    finally:
        server.shutdown();server.server_close();worker.join()
    denied={}
    for name,fixture in rejects.items():
        receipt,shot=m.intake(exe,fixture,RECOVERY_PROFILE,Path("/usr/bin/inkscape"))
        assert shot is None
        denied[name]=receipt
    m.write_json(a.output,{"scope":"Authored controls, never included in upstream CSS percentage",
                         "native_sha256":hashlib.sha256(exe.read_bytes()).hexdigest(),"chromium_sha256":m.capture.CHROME_PIN,
                         "viewport":{"width":800,"height":600,"device_scale":1},
                         "cases":records,"denied":denied,"cases_verified":sum(v["verified"] for v in records.values())})
    if not all(v["verified"] for v in records.values()):
        raise SystemExit(1)


if __name__=="__main__":
    main()
