"""Verify document-node capacity independently from painted output or HTML conformance."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

from linked_css_v19 import BASE, unpack, chromium_identity, sync_playwright, write_json

CAP = 4096
OPEN = b"<!doctype html>" + BASE + b"<div hidden>"
CLOSE = b'</div><button id=proof>Proof</button>'
SIZE = 57_500
VIEWPORT = {"width": 500, "height": 240}
SPAN = b"<span></span>"


def document(payload):
    padding = SIZE - len(OPEN) - len(payload) - len(CLOSE) - 7
    assert padding >= 0
    return OPEN + payload + b"<!--" + b" " * padding + b"-->" + CLOSE


def native(exe, source):
    p = subprocess.run([str(exe), "snapshot", "--viewport", "500", "240"],
                       input=source, capture_output=True, timeout=10)
    if p.returncode == 0:
        if p.stderr:
            raise ValueError("Unexpected diagnostic on successful render")
        frame = json.loads(p.stdout)
        return {"render": unpack(frame), "action_source_id": frame["actions"][0]["id"]}
    if p.returncode != 1 or p.stdout:
        raise ValueError("Missing explicit failure, or partial frame published")
    return {"rejected": p.stderr.decode().strip().removeprefix("zig-styled-browser: ")}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for arg in ("chromium", "old-zig", "zig", "output"):
        ap.add_argument("--" + arg, type=Path, required=True)
    args = ap.parse_args()
    c, version, sha = chromium_identity(args.chromium, "158.0.8127.107")
    rows = []
    cases = (
        ("small", SPAN, None, None),
        ("wide-2048", SPAN * (2048 - 4), "NodeLimit", None),
        ("wide-exact", SPAN * (CAP - 4), "NodeLimit", None),
        ("wide-plus-one", SPAN * (CAP - 3), "NodeLimit", "NodeLimit"),
        ("deep-exact", b"<span>" * 63 + b"</span>" * 63, None, None),
        ("deep-plus-one", b"<span>" * 64 + b"</span>" * 64, "DepthLimit", "DepthLimit"),
    )
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(c), chromium_sandbox=True,
            headless=True, args=["--disable-background-networking", "--disable-sync"])
        context = browser.new_context(viewport=VIEWPORT, offline=True)
        page = context.new_page()
        for name, payload, before, after in cases:
            source = document(payload)
            page.set_content(source.decode(), wait_until="load")
            reference = page.evaluate(r"""() => {
                const e=document.getElementById("proof"),r=e.getBoundingClientRect(),s=getComputedStyle(e);
                const toHex=x=>"#"+[...x.matchAll(/\d+/g)].slice(0,3).map(
                    ([n])=>Number(n).toString(16).padStart(2,"0")).join("");
                const w=document.createTreeWalker(document,NodeFilter.SHOW_ELEMENT|NodeFilter.SHOW_TEXT);
                const children=new Map(),depth=new Map([[document,-1]]);
                let nodes=0,maxDepth=0,widest=0;
                while(w.nextNode()){
                    const n=w.currentNode,p=n.parentNode,d=depth.get(p)+1;
                    depth.set(n,d);maxDepth=Math.max(maxDepth,d);
                    const count=(children.get(p)||0)+1;children.set(p,count);widest=Math.max(widest,count);
                    ++nodes;
                }
                return {render:{name:e.textContent,rect:{x:r.x,y:r.y,width:r.width,height:r.height},
                    background:toHex(s.backgroundColor),color:toHex(s.color)},
                    structure:{nodes,max_depth:maxDepth,widest_parent:widest}};
            }""")
            a,b = native(args.old_zig.resolve(),source),native(args.zig.resolve(),source)
            parity = all(got.get("render")==reference["render"] if expected is None
                         else got=={"rejected":expected}
                         for got, expected in ((a,before),(b,after)))
            rows.append({"case":name,"bytes":len(source),"sha256":hashlib.sha256(source).hexdigest(),
                         "chromium":reference,"old_zig":a,"zig":b,
                         "status":"matched_contract" if parity else "mismatch"})
        context.close()
        browser.close()
    report={"scope":"Owned equal-byte markup; success matches Chromium paint and action. Expected resource denials are limits, not Chromium matches.",
            "browser":{"version":version,"sha256":sha},
            "native_sha256":hashlib.sha256(args.zig.read_bytes()).hexdigest(),
            "baseline_sha256":hashlib.sha256(args.old_zig.read_bytes()).hexdigest(),"cases":rows}
    write_json(args.output,report)
    print(json.dumps({r["case"]:r["status"] for r in rows}),flush=True)
    return any(r["status"]!="matched_contract" for r in rows)


if __name__ == "__main__":
    raise SystemExit(main())
