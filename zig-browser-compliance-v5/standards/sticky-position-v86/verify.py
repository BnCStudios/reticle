#!/usr/bin/env python3
"""Exact Chromium differential for text-free ordinary native sticky frames."""
import argparse, hashlib, io, json, subprocess
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

SIZE = (180, 120)
CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
URL = "https://fixture.invalid/sticky"

def sha(b):
    return hashlib.sha256(b).hexdigest()

def fixture(overflow="", inset="top:0", position="sticky", height=20, spacer=40, other="", track=""):
    return (f"<!doctype html><style>body{{margin:0}}section{{width:100px;height:210px;background:#ddd;{overflow};{track}}}"
            f"#spacer{{height:{spacer}px}}#target{{height:{height}px;width:60px;background:green;"
            f"position:{position};{inset};{other}}}#sibling{{height:35px;background:red}}#tail{{height:300px}}"
            f"</style><section id=track><div id=spacer></div><div id=target></div><div id=sibling>"
            f"</div></section><div id=tail></div>")

def rgb(image):
    return Image.open(io.BytesIO(image)).convert("RGB").tobytes()

def run(args):
    assert sha(args.chromium.read_bytes()) == CHROMIUM_SHA
    base = [str(args.renderer), "snapshot", "--certify-static", "--standards-body-flow",
            "--font-regular", str(args.font), "--viewport", *map(str, SIZE)]
    rows = []
    builds = [(ov, fixture(overflow="overflow:" + ov if ov != "visible" else ""), (0, 20, 50, 80, 100, 195, 205))
              for ov in ("visible", "hidden", "clip")]
    builds += [
        ("relative-control", fixture(position="relative"), (0, 50, 100, 195)),
        ("positive-top", fixture(inset="top:10px"), (0, 50, 195)),
        ("negative-top", fixture(inset="top:-8px"), (0, 50, 195)),
        ("leaf-stacking", fixture(other="z-index:-1", track="background:transparent"), (0, 50)),
        ("bottom", fixture(inset="bottom:0", spacer=95), (0, 10, 25, 100, 195)),
        ("pressure", fixture(inset="top:10px;bottom:10px", height=105, spacer=25), (0, 30, 65, 115)),
        ("percentage", fixture(inset="top:25%"), (0, 50, 100, 195)),
        ("nearest-padding", fixture("overflow:hidden", inset="top:50px", track="border-top:5px solid blue;padding-top:10px"), (0, 50, 100, 195)),
        ("nearest-padding-percent", fixture("overflow:hidden", inset="top:30%", track="border-top:5px solid blue;padding:10px 0 15px"), (0, 25, 50, 100, 195)),
        ("nearest-bottom", fixture("overflow:hidden", inset="bottom:120px", track="border-top:5px solid blue;padding:10px 0 15px", spacer=95), (0, 25, 50, 100, 195)),
    ]
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(args.chromium), chromium_sandbox=True,
            args=["--hide-scrollbars","--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        context = browser.new_context(viewport=dict(zip(("width","height"), SIZE)), device_scale_factor=1,
                                     service_workers="block", java_script_enabled=False, offline=True)
        def route(request):
            if request.request.url == URL:
                return request.fulfill(status=200, content_type="text/html; charset=utf-8", body=source)
            return request.abort()
        context.route("**/*", route)
        page, svg = context.new_page(), context.new_page()
        css_probe = page.evaluate("() => [CSS.supports('position','-webkit-sticky'),CSS.supports('position','sticky')]")
        assert css_probe == [False, True]
        for name, source, offsets in builds:
            page.goto(URL, wait_until="load")
            for y in offsets:
                info = page.evaluate("""y => {
                    window.scrollTo(0,y);
                    const box = id => {const r = document.getElementById(id).getBoundingClientRect(); return [r.x,r.y,r.width,r.height];};
                    return {scroll:window.scrollY, target:box('target'), sibling:box('sibling'), track:box('track'),
                            hit:document.elementFromPoint(20,10)?.id};
                }""", y)
                assert info["scroll"] == y
                want = rgb(page.screenshot(animations="disabled"))
                native = subprocess.run([*base, "--sticky-scroll-snapshot", "--scroll", str(y)], input=source.encode(),
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10)
                assert native.returncode == 0, (name,y,native.stderr.decode())
                document = json.loads(native.stdout)
                assert not document["actions"]
                svg.set_content("<style>body{margin:0}</style>" + document["svg"])
                got = rgb(svg.screenshot(animations="disabled"))
                rows.append({"name":name, "offset":y, "fixture_sha256":sha(source.encode()), "chromium":info,
                             "chromium_rgb_sha256":sha(want), "zig_rgb_sha256":sha(got),
                             "native_frame_sha256":sha(native.stdout), "same":got==want})
                if got != want:
                    Image.frombytes("RGB",SIZE,want).save(args.output.parent / f"{name}-{y}-chromium.png")
                    Image.frombytes("RGB",SIZE,got).save(args.output.parent / f"{name}-{y}-zig.png")
        context.close()
        browser.close()
    by = {(row["name"], row["offset"]):row["chromium"] for row in rows}
    assert by["clip",80]["target"][1] == 0 and by["hidden",80]["target"][1] == -40
    assert by["clip",195]["target"][1] == -5 and by["relative-control",100]["target"][1] == -60
    for row in [r for r in rows if r["name"] in {"visible","clip","hidden","relative-control"}]:
        assert row["chromium"]["sibling"][1] + row["offset"] == 60
    controls = []
    for name, source, y, extra in [
        ("left-inset", fixture(inset="top:0;left:3px"), 0, []),
        ("scroll-range", fixture(), 1000, []),
        ("auto-scrollport", fixture(overflow="overflow:auto"), 100, []),
        ("sticky-margin", fixture(other="margin-top:2px"), 100, []),
        ("clip-ink-overflow", fixture(overflow="overflow:clip", track="width:50px"), 50, []),
        ("clip-rounding", fixture(overflow="overflow:clip", track="border-radius:8px"), 50, []),
        ("root-overflow", fixture().replace("body{margin:0}", "html{overflow:hidden}body{margin:0}"), 50, []),
        ("mix-relative-and-sticky", fixture().replace("#sibling{height", "#sibling{position:relative;height"), 0, []),
        ("legacy-certifier", fixture(), None, []),
        ("first-frame-then-scroll", fixture(), 0, ["--fixed-first-frame"]),
    ]:
        scroll = [] if y is None else ["--sticky-scroll-snapshot", "--scroll", str(y)]
        got = subprocess.run([*base, *scroll, *extra], input=source.encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10)
        assert got.returncode and not got.stdout, (name, got.returncode, got.stdout[:30], got.stderr.decode())
        controls.append({"name":name, "fixture_sha256":sha(source.encode()), "reason":got.stderr.decode().splitlines()[-1]})
    final = {"scope":"Authored first/static scroll snapshots, not original WPT or action support. Both inputs bounded and offline.",
             "renderer_sha256":sha(args.renderer.read_bytes()),"chromium_sha256":CHROMIUM_SHA,
             "prefix_chromium_support":css_probe,"rows":rows,"atomic_refusals":controls}
    args.output.write_text(json.dumps(final,indent=2,sort_keys=True)+"\n")
    failures = [(r["name"],r["offset"]) for r in rows if not r["same"]]
    print(json.dumps({"same":len(rows)-len(failures),"total":len(rows),"failures":failures,"refusals":len(controls)}))
    assert not failures

if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__)
    for k in ("renderer","chromium","font","output"):
        a.add_argument(f"--{k}",type=lambda p:Path(p).resolve(),required=True)
    run(a.parse_args())
