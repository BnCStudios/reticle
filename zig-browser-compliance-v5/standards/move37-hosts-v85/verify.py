#!/usr/bin/env python3
"""Verify actual multi-host first-frame paint and action geometry against Chromium."""
import argparse
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "https://fixture.invalid/"
WIDTH, HEIGHT = 400, 420
BASE = (
    "body{margin:0;background:white}"
    ".host{display:block;container-type:inline-size;width:180px;height:130px;"
    "box-sizing:border-box;background:yellow}"
    ".inner{width:95px;height:50px;background:gray}"
    ".mid{width:135px;height:90px;background:silver}"
    ".short{width:80px;height:25px;background:gray}"
    "button{display:block;appearance:none;box-sizing:border-box;padding:0;margin:0;"
    "border:none;width:30px;height:20px;background:red}"
)
GOOD = ".target{width:55px;background:lime}"
ACTION = '<button class="target" type="button" aria-label="Target"></button>'


def cq(prelude, css=GOOD):
    return f"@container {prelude}{{{css}}}"


def host(classes="", descendants=ACTION):
    return f'<div class="host {classes}">{descendants}</div>'


def html(css, markup):
    style = (BASE + css).encode()
    doc = b"<!doctype html><html><head><style>" + style + b"</style></head><body>" + markup.encode() + b"</body></html>"
    return doc, style


def sha(content):
    return sha256(content).hexdigest()


def observe_native(binary, source, opt=True):
    flags = ["--container-first-frame"] if opt else []
    return subprocess.run([str(binary), "snapshot", "--certify-static", "--fixed-first-frame",
                           "--standards-body-flow", *flags, "--viewport", str(WIDTH), str(HEIGHT)],
                          input=source, capture_output=True, timeout=20)


@dataclass(frozen=True)
class Case:
    css: str
    markup: str
    host_widths: tuple
    action_widths: tuple
    conditions: tuple
    paint_widths: tuple = ()


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("baseline", "candidate", "chromium", "out"):
        p.add_argument("--" + arg, required=True, type=Path)
    a = p.parse_args()
    bins = {name: getattr(a, name).resolve() for name in ("baseline", "candidate", "chromium")}
    pins = {name: sha(path.read_bytes()) for name, path in bins.items()}
    assert pins["chromium"] == PIN
    gt = cq("(width > 120px)")
    nested = host(descendants=host("inner") + ACTION)
    opposite = host("short") + host()
    cases = {
        "sibling-false-true": Case(gt, opposite, (80,180), (30,55), (1,1)),
        "sibling-true-false": Case(gt, host() + host("short"), (180,80), (55,30), (1,1)),
        "nearest-false-never-falls-back": Case(gt, nested, (180,95), (30,55), (1,1)),
        "nearest-true-outer-false": Case(cq("(width < 120px)"), nested, (180,95), (55,30), (1,1)),
        "three-nested-hosts": Case(gt, host(descendants=host("mid", host("inner") + ACTION) + ACTION), (180,135,95), (30,55,55), (2,1)),
        "ordered-rule-stack-on-nearest": Case(cq("(width > 90px)",cq("(width < 120px)")), nested, (180,95), (55,30), (1,1)),
        "nested-and-sibling-owner": Case(gt, nested + host("short") + host(), (180,95,80,180), (30,55,30,55), (2,2)),
        "derive-inner-width-from-outer": Case(cq("(width > 120px)", ".inner{width:70px}") + cq("(width < 80px)"),
                                              nested, (180,70), (55,30), (2,1)),
        "padded-inner-content-not-border": Case(
            ".inner{padding:0 4px;border:2px solid black}" + cq("(width < 90px)"), nested, (180,83), (55,30), (1,1)),
        "padded-outer-content-not-border": Case(
            ".wide{padding:0 5px;border:3px solid black}" + cq("(width > 170px)"), host("wide")+host(), (164,180), (30,55), (1,1)),
        "fractional-siblings-same-painted-width": Case(
            ".up{width:100.34375px}.down{width:100.1875px}" + cq("(width >= 100.25px)"), host("down")+host("up"),
            (100.1875,100.34375), (30,55), (1,1)),
    }
    # These three require no authored nested control. They isolate the
    # baseline singleton-host refusal itself, not the widened action scope.
    plain = '<div class="target box"></div>'
    plain_style = ".box{display:block;width:30px;height:20px;background:red}"
    cases.update({
        "sibling-paint-without-controls": Case(plain_style+gt,host("short",plain)+host("",plain),(80,180),(),(1,1),(30,55)),
        "nested-paint-without-controls": Case(plain_style+gt,host("",host("inner",plain)+plain),(180,95),(),(1,1),(30,55)),
        "ordinary-ancestor-between-nearest-and-leaf": Case(
            plain_style+".middle{display:block;width:85px}" + gt,
            host("",host("inner",'<div class="middle">'+plain+"</div>")+plain),(180,95),(),(1,1),(30,55)),
    })
    failures = {
        "nine-hosts": html(gt, host("short") * 9)[0],
        "sibling-is-not-ancestor": html(gt, host() + ACTION)[0],
        "second-host-empty-height": html(".short{height:0}" + gt, host()+host("short",""))[0],
        "intervening-nonnative-host-basis": html(gt, host(descendants='<div class="middle">'+host("inner")+"</div>"))[0],
        "nested-fractional-host": html(".inner{width:95.25px}" + gt, nested)[0],
        "fractional-parent-of-registry-host": html(".host{width:180.5px}" + gt, nested)[0],
        "named-nearest-remains-unproved": html(cq("nearest (width > 120px)"), nested)[0],
        "block-axis-remains-unproved": html(cq("(height > 30px)"), nested)[0],
        "second-host-auto-width": html(".short{width:auto}"+gt, host()+host("short"))[0],
    }
    result = {"pins": pins, "positive": {}, "negative": {}}
    with TemporaryDirectory() as tmp, sync_playwright() as driver:
        tmp = Path(tmp)
        b = driver.chromium.launch(executable_path=str(bins["chromium"]), chromium_sandbox=True,
                                   args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
        for name, case in cases.items():
            source, css = html(case.css,case.markup)
            before = observe_native(bins["baseline"], source)
            without_mode = observe_native(bins["candidate"], source, opt=False)
            now = observe_native(bins["candidate"], source)
            assert before.returncode and not before.stdout, (name,before.stderr)
            if case.paint_widths:
                assert b"UnprovenContainerFrame" in before.stderr, (name,before.stderr)
            assert without_mode.returncode and not without_mode.stdout, name
            assert now.returncode == 0,(name,now.stderr)
            n = json.loads(now.stdout)
            cert = n["certificate"]
            receipt = cert["container_frame"]
            assert cert["source_sha256"] == sha(css)
            assert (receipt["applied"],receipt["not_matched"]) == case.conditions,(name,receipt,case.conditions)
            c = b.new_context(viewport={"width":WIDTH,"height":HEIGHT},offline=True,java_script_enabled=False,
                              service_workers="block",device_scale_factor=1)
            c.route("**/*", lambda r: r.fulfill(status=200, body=source, content_type="text/html") if r.request.url == URL else r.abort())
            page = c.new_page()
            assert page.goto(URL).ok
            obs = page.evaluate("""() => {
                const listen=e=>{const r=e.getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height};};
                const hostWidths=[...document.querySelectorAll('.host')].map(e=>{
                    const rect=listen(e), s=getComputedStyle(e);
                    const fields=['paddingLeft','paddingRight','borderLeftWidth','borderRightWidth'];
                    return rect.width-fields.reduce((acc,k)=>acc+parseFloat(s[k]),0);
                });
                const actions=[...document.querySelectorAll('button')].map(e=>{
                    const rect=listen(e);
                    return {rect,queryHit:document.elementFromPoint(rect.x+40,rect.y+10)===e};
                });
                const paintWidths=[...document.querySelectorAll('.box')].map(e=>listen(e).width);
                return {hostWidths,actions,paintWidths};
            }""")
            pixels = Image.open(BytesIO(page.screenshot())).convert("RGB").tobytes()
            c.close()
            assert tuple(obs["hostWidths"]) == case.host_widths,(name,obs)
            assert tuple(obs["paintWidths"]) == case.paint_widths,(name,obs)
            assert receipt["used_inline_px64"] == case.host_widths[0]*64,(name,receipt)
            assert tuple(x["rect"]["width"] for x in obs["actions"]) == case.action_widths,(name,obs)
            assert [x["rect"] for x in n["actions"]] == [x["rect"] for x in obs["actions"]],(name,n["actions"],obs)
            assert [x["queryHit"] for x in obs["actions"]] == [w>40 for w in case.action_widths],(name,obs)
            svg, png = tmp/"native.svg", tmp/"native.png"
            svg.write_text(n["svg"])
            subprocess.run(["inkscape",str(svg),"--export-filename="+str(png)],capture_output=True,check=True,timeout=20)
            ours = Image.open(png).convert("RGB").tobytes()
            assert ours == pixels,(name,sha(ours),sha(pixels))
            result["positive"][name] = {"document_sha256":sha(source),"source_sha256":sha(css),"rgb_sha256":sha(pixels),
                                        "native_actions":n["actions"],"chromium":obs,"receipt":receipt,
                                        "baseline_refusal":before.stderr.decode().splitlines()[0]}
        b.close()
    for name, doc in failures.items():
        failed=observe_native(bins["candidate"],doc)
        assert failed.returncode and not failed.stdout,(name,failed.stderr)
        result["negative"][name]=failed.stderr.decode().splitlines()[0]
    a.out.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
