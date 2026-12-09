"""Project exact WPT color literals into owned rendering probes; do not execute WPT scripts."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess

from linked_css_v19 import chromium_identity, sync_playwright, unpack, write_json
from wide_css import REVISION, git_blobs, verified_bytes

PINNED = ["color-computed-hsl.html", "color-computed-hwb.html", "color-invalid-hsl.html"]
PREFIX = "css/css-color/parsing/"
ROW = re.compile(r'^\s*\[("(?:[^"\\]|\\.)*"),\s*("(?:[^"\\]|\\.)*")', re.M)
OPAQUE = re.compile(r"rgb\((\d+), (\d+), (\d+)\)")
SAFE = re.compile(r"(?:hsl|hsla|hwb)\([a-z\d,.+% /()\-\t]*\)", re.I | re.ASCII)
DOCUMENT = """<!doctype html><style>body{{margin:16px}}button{{display:block; width:140px;
height:40px; box-sizing:border-box; border-width:0px; background-color: {0}; color: {0}}}
</style><button>Proof</button>"""


def run(exe, source):
    r = subprocess.run([exe,"snapshot"],input=source.encode(),capture_output=True,timeout=8)
    if r.returncode == 0:
        rendered = unpack(json.loads(r.stdout))
        if rendered["background"] != rendered["color"]:
            raise ValueError("Foreground and background resolve differently")
        return rendered["background"]
    if r.returncode != 1 or r.stdout:
        raise ValueError("Unexpected failure or partial frame")
    return {"unsupported":r.stderr.decode().strip().removeprefix("zig-styled-browser: ")}


def hex_color(css):
    m = OPAQUE.fullmatch(css)
    return "#" + "".join(f"{int(ch):02x}" for ch in m.groups()) if m else None


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("git-tree","source","chromium","old-zig","zig","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    p.add_argument("--strict", action="store_true", help="Reject missing opaque projection results")
    a=p.parse_args()
    blobs=git_blobs(a.git_tree)
    c,version,sha=chromium_identity(a.chromium,"158.0.8127.107")
    sources=[]
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(c),headless=True,chromium_sandbox=True,
                                   args=["--disable-background-networking","--disable-sync"])
        ctx=browser.new_context(offline=True)
        page=ctx.new_page()
        for name in PINNED:
            rel=PREFIX+name
            up=verified_bytes(a.source/rel,blobs[rel])
            rows_here=list(ROW.finditer(up.decode()))
            if not rows_here:
                raise ValueError("No expected fixture entries")
            sources.append({"test":rel,"sha256":hashlib.sha256(up).hexdigest(),"records":len(rows_here)})
            for i, m in enumerate(rows_here):
                value, expected=map(json.loads,m.groups())
                invalid="invalid" in name
                row={"test":name,"index":i,"value":value,"upstream":None if invalid else expected}
                if not SAFE.fullmatch(value):
                    row["status"]="outside_literal_projection"
                elif not invalid and not hex_color(expected):
                    row["status"]="outside_opaque_srgb_projection"
                else:
                    # The input is inert literal data for Chromium; only a closed
                    # CSS character set can reach generated Zig fixture markup.
                    page.set_content("<button>Proof</button>")
                    native_ref=page.evaluate("""value=>{
                       const b=document.querySelector('button');
                       b.style.color=value;
                       return {accepted:b.style.color!=='',computed:getComputedStyle(b).color};
                    }""",value)
                    old, got=(run(exe.resolve(),DOCUMENT.format(value)) for exe in (a.old_zig,a.zig))
                    row.update({"chromium":native_ref,"baseline":old,"zig":got})
                    if invalid:
                        row["status"]="invalid_rejected" if not native_ref["accepted"] and isinstance(got,dict) else "invalid_disagreement"
                    elif native_ref["computed"] != expected:
                        row["status"]="reference_disagreement"
                    elif got == hex_color(expected):
                        row["status"]="match"
                    elif isinstance(got,dict):
                        row["status"]="engine_unsupported"
                    else:
                        row["status"]="mismatch"
                rows.append(row)
        ctx.close()
        browser.close()
    counts=Counter(r["status"] for r in rows)
    report={"scope":"Exact literals and expected strings from three pinned WPT source lists. Owned render/CSSOM comparison, not official testharness execution.",
            "revision":REVISION,"browser":{"version":version,"sha256":sha},"sources":sources,
            "native_sha256":hashlib.sha256(a.zig.read_bytes()).hexdigest(),
            "baseline_sha256":hashlib.sha256(a.old_zig.read_bytes()).hexdigest(),
            "counts":dict(counts),"baseline_matches":sum(hex_color(r["upstream"] or "")==r.get("baseline")
              for r in rows if isinstance(r.get("baseline"),str)), "rows":rows}
    write_json(a.output,report)
    print(report["counts"],flush=True)
    return int(bool(counts["mismatch"] or counts["invalid_disagreement"] or
                    (a.strict and (counts["engine_unsupported"] or counts["reference_disagreement"]))))


if __name__=="__main__":
    raise SystemExit(main())
