#!/usr/bin/env python3
"""Run the actual Zig snapshot and independent Chromium on owned nested queries."""
import argparse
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
HOST_WIDTH = 6422  # 100.34375 CSS px content, 112.34375 CSS px border
BASE = (
    "body{margin:0;background:white}"
    ".pane{display:block;container-type:inline-size;width:112.34375px;height:55px;"
    "box-sizing:border-box;background:yellow;padding:0 4px;border:2px solid black}"
    "button{display:block;appearance:none;box-sizing:border-box;padding:0;margin:0;"
    "border:none;width:30px;height:20px;background:red}"
    ".after{background:blue}"
)
HTML = ('<div class="pane"><button class="target" type="button" aria-label="Target"></button></div>'
        '<button class="after" type="button" aria-label="After"></button>')
GOOD = ".target{width:55px;background:lime}"
ABOVE = "(width > 100.25px)"
BELOW = "(width < 101px)"
FALSE = "(width = 110px)"


def cq(prelude, css):
    return f"@container {prelude}{{{css}}}"


def media(prelude, css):
    return f"@media {prelude}{{{css}}}"


def html(css, markup=HTML):
    style = (BASE + css).encode()
    doc = b"<!doctype html><html><head><style>" + style + b"</style></head><body>" + markup.encode() + b"</body></html>"
    return doc, style


def sha(b):
    return sha256(b).hexdigest()


def native(binary, source, width=400, opted=True):
    mode = ["--container-first-frame"] if opted else []
    return subprocess.run([str(binary), "snapshot", "--certify-static", "--fixed-first-frame",
                           "--standards-body-flow", *mode, "--viewport", str(width), "160"],
                          input=source, capture_output=True, timeout=20)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("baseline", "candidate", "chromium", "out"):
        p.add_argument("--" + arg, required=True, type=Path)
    a = p.parse_args()
    binaries = {k: getattr(a, k).resolve() for k in ("baseline", "candidate", "chromium")}
    pins = {k: sha(v.read_bytes()) for k, v in binaries.items()}
    assert pins["chromium"] == PIN

    stack = cq(ABOVE, cq(BELOW, GOOD))
    mixed = cq(ABOVE, media("(min-width:400px)", cq(BELOW, GOOD)))
    layered = ("@layer first,last;"
               "@layer first{" + media("(min-width:400px)", cq(ABOVE, cq(BELOW, ".target{width:57px!important;background:lime!important}"))) + "}"
               "@layer last{.target{width:34px!important;background:red!important}}")
    identical = cq(ABOVE, cq(BELOW, GOOD)) + cq(FALSE, cq(BELOW, GOOD))
    cases = {
        "both-match": (stack, 400, 55, (1, 0)),
        "only-outer-misses": (cq(FALSE, cq(BELOW, GOOD)), 400, 30, (0, 1)),
        "only-inner-misses": (cq(ABOVE, cq(FALSE, GOOD)), 400, 30, (0, 1)),
        "both-miss": (cq(FALSE, cq(FALSE, GOOD)), 400, 30, (0, 1)),
        "outer-negated": (cq("not (width >= 101px)", cq(ABOVE, GOOD)), 400, 55, (1, 0)),
        "inclusive-and-logical": (cq("(width = 100.34375px)", cq("(inline-size >= 100.34375px)", GOOD)), 400, 55, (1, 0)),
        "four-bound-guards": (cq(ABOVE, cq("(width > 6rem)", cq(BELOW, cq("(inline-size > 100px)", GOOD)))), 400, 55, (1, 0)),
        "layer-and-media-match": (layered, 400, 57, (1, 0)),
        "layer-and-media-cut": (layered, 399, 34, (0, 0)),
        "media-between-container-match": (mixed, 400, 55, (1, 0)),
        "media-between-container-cut": (mixed, 399, 30, (0, 0)),
        "identical-leaves-distinct-guards": (identical, 400, 55, (1, 1)),
        "outside-short-and-nested-long": (cq(ABOVE, GOOD) + cq(ABOVE, cq(BELOW, ".target{width:56px;background:lime}")), 400, 56, (2, 0)),
    }
    # Valid but unresolved eligibility is never converted into false by a
    # preceding guard. A named guard is still outside one-host certification.
    negatives = {
        "fifth-guard": (cq(ABOVE, cq(ABOVE, cq(ABOVE, cq(BELOW, cq(BELOW, GOOD))))), "UnprovedNestedContainerScope"),
        "layer-under-guard": (cq(ABOVE, "@layer late{" + cq(BELOW, GOOD) + "}"), "UnprovedNestedContainerScope"),
        "layer-definition-under-guard": (cq(ABOVE, "@layer x,y;" + cq(BELOW, GOOD)), "UnprovedNestedContainerScope"),
        "block-axis-under-false-outer": (cq(FALSE, cq("(height > 20px)", GOOD)), "UnprovenConditionalRule"),
        "named-inner-under-false-outer": (cq(FALSE, cq("pane " + BELOW, GOOD)), "UnprovenContainerFrame"),
        "invalid-inner-under-false-outer": (cq(FALSE, cq("style(--token:yes)", GOOD)), "UnprovedCondition"),
    }
    result = {"pins": pins, "positive": {}, "negative": {}}
    with TemporaryDirectory() as d, sync_playwright() as driver:
        tmp = Path(d)
        b = driver.chromium.launch(executable_path=str(binaries["chromium"]), chromium_sandbox=True,
                                   args=["--disable-background-networking", "--host-resolver-rules=MAP * ~NOTFOUND"])
        for name, (css, vw, want_width, proof_counts) in cases.items():
            raw, style = html(css)
            before = native(binaries["baseline"], raw, vw)
            unopted = native(binaries["candidate"], raw, vw, opted=False)
            after = native(binaries["candidate"], raw, vw)
            assert before.returncode and not before.stdout and b"UnprovedNestedContainerScope" in before.stderr, name
            assert unopted.returncode and not unopted.stdout, name
            assert after.returncode == 0, (name, after.stderr)
            n = json.loads(after.stdout)
            receipt = n["certificate"]["container_frame"]
            assert n["certificate"]["source_sha256"] == sha(style)
            assert n["generation"] == receipt["generation"] == 1
            assert receipt["used_inline_px64"] == HOST_WIDTH
            assert (receipt["applied"], receipt["not_matched"]) == proof_counts, (name, receipt)
            c = b.new_context(viewport={"width":vw,"height":160},offline=True,java_script_enabled=False,
                              service_workers="block",device_scale_factor=1)
            c.route("**/*", lambda r: r.fulfill(status=200, body=raw, content_type="text/html") if r.request.url == URL else r.abort())
            page = c.new_page()
            assert page.goto(URL).ok
            ref = page.evaluate("""() => {
                const pane = document.querySelector('.pane'), target = pane.firstElementChild;
                const s = getComputedStyle(pane);
                const clear = ['paddingLeft','paddingRight','borderLeftWidth','borderRightWidth'];
                const content = pane.getBoundingClientRect().width-clear.reduce((acc,k)=>acc+parseFloat(s[k]),0);
                const rects=[target,document.querySelector('.after')].map(e=>{
                    const r=e.getBoundingClientRect(); return {x:r.x,y:r.y,width:r.width,height:r.height};
                });
                const hit = (x,y) => document.elementFromPoint(x,y)?.className || null;
                return {contentPx64:content*64,rects,hits:[hit(45,10),hit(10,65)]};
            }""")
            pixels = Image.open(BytesIO(page.screenshot())).convert("RGB").tobytes()
            c.close()
            assert ref["contentPx64"] == HOST_WIDTH and ref["rects"][0]["width"] == want_width, (name, ref)
            assert ref["hits"] == ["target" if want_width > 40 else "pane", "after"], (name, ref)
            assert [q["rect"] for q in n["actions"]] == ref["rects"], (name, n["actions"], ref)
            img = tmp / (name + ".png")
            svg = tmp / (name + ".svg")
            svg.write_text(n["svg"])
            subprocess.run(["inkscape", str(svg), "--export-filename=" + str(img)],check=True,capture_output=True,timeout=20)
            assert Image.open(img).convert("RGB").tobytes() == pixels, name
            result["positive"][name] = {"source_sha256":sha(style),"document_sha256":sha(raw),"rgb_sha256":sha(pixels),
                                        "chromium":ref,"actions":n["actions"],"receipt":receipt}
        b.close()
    for name, (css, error) in negatives.items():
        call = native(binaries["candidate"], html(css)[0])
        assert call.returncode and not call.stdout and error.encode() in call.stderr, (name,call.stderr)
        result["negative"][name] = error
    x, y = (result["positive"][k] for k in ("both-match", "only-outer-misses"))
    assert x["source_sha256"] != y["source_sha256"]
    assert x["receipt"]["compiler_sha256"] == y["receipt"]["compiler_sha256"]
    a.out.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
