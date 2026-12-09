"""Confirm Chromium-visible semantics the static proof must refuse to guess."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

CASES=(
 ("deferred-value-unknown", "<style>:root{--c:color-mix(in srgb,red,blue)}button{background:var(--c)}</style>", "", "UncertifiedComputedValue"),
 ("feature-query-might-hold", "<style>@supports (display:grid){button{background:green}}</style>", "", "FeatureQueryUnproven"),
 ("scripts-off-noscript-scope", "", "<noscript><style>button{background:green}</style></noscript>", "DocumentScopeUnproven"),
)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for v in ("chromium","native","output"):
        p.add_argument("--"+v,type=lambda s:Path(s).resolve(),required=True)
    a=p.parse_args()
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
    result=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=["--disable-background-networking","--disable-sync"])
        page=browser.new_page(offline=True,java_script_enabled=False)
        for ident,head,body,error in CASES:
            raw=(f"<!doctype html><html><head>{head}</head><body>{body}<button>Check</button></body></html>").encode()
            page.set_content(raw.decode())
            chrome=page.evaluate("() => getComputedStyle(document.querySelector('button')).backgroundColor")
            assert chrome in ("color(srgb 0.5 0 0.5)","rgb(0, 128, 0)"), (ident,chrome)
            native=subprocess.run([str(a.native),"snapshot","--certify-static"],input=raw,capture_output=True,timeout=8)
            assert native.returncode==1 and not native.stdout and error in native.stderr.decode(),(ident,native)
            result.append({"id":ident,"chrome_applied":chrome,"native_error":native.stderr.decode(),"native_frame":False})
        browser.close()
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Owned CSS refuses unsupported visible effects and scopes; not full parity",
        "native_sha256":hashlib.sha256(a.native.read_bytes()).hexdigest(),"cases":result},indent=2)+"\n")

if __name__=="__main__":
    main()
