#!/usr/bin/env python3
"""Paired first-frame oracle for the opt-in owned GET-form paint stage.

The browser source and stylesheet are the two exact pre-existing authored
loopback routes. Nothing navigates, submits a form, or adds standards credit.
Chromium types into the real field; the Zig static renderer is seeded with a
value, not sent an input event. This tests its passive paint only.
"""
from argparse import ArgumentParser
from contextlib import contextmanager
from hashlib import file_digest, sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from xml.sax.saxutils import escape
import json
import os
import resource

from PIL import ImageChops
from playwright.sync_api import sync_playwright

SIZE = (420, 260)
PAGE, CSS = "/start", "/theme.css"
WIRE = [["GET", PAGE], ["GET", CSS]]
CAPTURE_ORIGIN = "https://form-reference.invalid"
BASE = ["--certify-static", "--fixed-first-frame", "--standards-body-flow", "--viewport", "420", "260"]
RING, RING_COUNT = (52, 86, 120), 1352
INTERIOR = (8, 32, 168, 56)
BASELINE = "a95378a2bfb39c791a9a362aeded5e5544e37bf5b8b5ea397567d145a76eb154"
REPLAY = "28b4649882778587b51ccd04110cb21dcf6019196ed6e1ddf6a33fbc207d026f"
CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT_R = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
FONT_B = "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
PINS = {
    "named.html": "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a",
    "unnamed.html": "8b07c42d5e0e7bc8391b81d68a2d8b70bbc95fe9c751b724e5b56b60589eb74a",
    "theme.css": "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792",
    "load.png": "882cd5d5befd3350f00ae4be53f8b981571c858d7b07e4d0dcc18b58aed4746d",
    "back.png": "dd15877ce3c8e44dcdb2ef8b88dab60004d061e9d30b0bdc9d5b3e5cdd917b28",
}
VALUES = {
    "accent": "café & tea+?",
    "ascii": "cafe & tea+?",
    "literal_spaces": "A  &amp;  Z",
    "collapsed": "A &amp; Z",
    "decoded": "A  &  Z",
}


def demand(test, detail):
    if not test:
        raise ValueError(detail)


def sha(raw):
    return sha256(raw).hexdigest()


def digest(path):
    with path.open("rb") as fp:
        return file_digest(fp, "sha256").hexdigest()


def load_replay(path, expected):
    demand(digest(path) == expected, "Replay code digest")
    spec = spec_from_file_location("pinned_static_replay", path)
    demand(spec is not None and spec.loader is not None, "Replay import")
    replay = module_from_spec(spec)
    spec.loader.exec_module(replay)
    replay.VIEW = SIZE
    return replay


@contextmanager
def serve(assets):
    wire = []
    class Handler(BaseHTTPRequestHandler):
        def parse_request(self):
            if not super().parse_request():
                return False
            wire.append([self.command, self.path])
            if self.command != "GET":
                self.send_error(405)
                return False
            return True

        def do_GET(self):
            if self.path not in assets:
                self.send_error(404)
                return
            mime, raw = assets[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime + "; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self'; form-action 'self'")
            self.end_headers()
            self.wfile.write(raw)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        worker = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05})
        worker.start()
        try:
            yield server.server_port, wire
        finally:
            server.shutdown()
            worker.join()


def assets(src, profile):
    return {
        PAGE: ("text/html", src[profile+".html"]),
        CSS: ("text/css", src["theme.css"]),
    }


def verify_fonts(root, regular):
    fontdir = root/"fonts"
    fontdir.mkdir()
    (fontdir/"NotoSans-Regular.ttf").symlink_to(regular)
    fonts = root/"fonts.conf"
    fonts.write_text(f"<fontconfig><dir>{escape(str(fontdir))}</dir>"
                     f"<cachedir>{escape(str(root/'fonts-cache'))}</cachedir></fontconfig>")
    return {**os.environ, "FONTCONFIG_FILE":str(fonts)}


def chrome_reference(binary, src, regular):
    demand(digest(binary) == CHROMIUM, "Chromium digest")
    proof = {}
    with TemporaryDirectory(prefix="preview-ref-") as name, sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(binary), chromium_sandbox=True,
                                     env=verify_fonts(Path(name), regular), args=[
            "--disable-background-networking", "--disable-sync",
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        demand(browser.version == "158.0.8127.107", "Chromium version")
        for tag, value in VALUES.items():
            app = assets(src, "named")
            with serve(app) as (port, wire):
                origin = f"http://127.0.0.1:{port}"
                denied = []
                def intercept(route):
                    if route.request.method == "GET" and route.request.url in {origin+path for path in app}:
                        route.continue_()
                    else:
                        denied.append([route.request.method, route.request.url])
                        route.abort()
                ctx = browser.new_context(viewport={"width":SIZE[0], "height":SIZE[1]}, device_scale_factor=1,
                                          java_script_enabled=False, service_workers="block")
                ctx.route("**/*", intercept)
                p = ctx.new_page()
                p.set_default_timeout(6000)
                demand(p.goto(origin+PAGE).ok, tag+": navigation")
                p.mouse.click(88,44)
                p.keyboard.insert_text(value)
                p.mouse.click(SIZE[0]-2, SIZE[1]-2)
                value_and_focus = p.evaluate("""() => [
                    document.getElementById("query").value, document.activeElement.localName,
                    document.getElementById("query").validity.valueMissing]""")
                demand(value_and_focus == [value,"body",False], (tag, value_and_focus))
                proof[tag] = p.screenshot(caret="initial")
                ctx.close()
                demand(wire == WIRE and not denied, (tag, wire, denied))
        browser.close()
    return proof


def rect_points(rect):
    x0,y0,x1,y1 = rect
    return {(x,y) for y in range(y0,y1) for x in range(x0,x1)}


def inks(im, points, threshold=180):
    return {(x,y) for x,y in points if max(im.getpixel((x,y))) < threshold}


def bounds(points):
    return [min(x for x,_ in points), min(y for _,y in points),
            max(x for x,_ in points), max(y for _,y in points)] if points else None


def ring_pixels(im):
    return {(x,y) for y in range(im.height) for x in range(im.width) if im.getpixel((x,y)) == RING}


def changed(a, b):
    diff = ImageChops.difference(a, b)
    raw = diff.tobytes()
    return {(i % diff.width,i // diff.width) for i,(r,g,b) in enumerate(zip(raw[::3],raw[1::3],raw[2::3]))
            if r or g or b}


def glyph_proof(im, reference, case):
    points = rect_points(INTERIOR)
    r, z = inks(reference, points), inks(im, points)
    rb, zb = bounds(r), bounds(z)
    demand(rb is not None and zb is not None and len(z) > 40, (case, rb, zb))
    # Compare shape after permitting one pixel of rasterizer snapping, and use
    # edge bounds to keep resolution, start, baseline, and advance honest.
    overlap = 0.0
    for dy in (-1,0,1):
        for dx in (-1,0,1):
            aligned = {(x+dx,y+dy) for x,y in z}
            overlap = max(overlap, len(aligned & r)/len(aligned | r))
    demand(all(abs(v-w) <= 2 for v,w in zip(rb,zb,strict=True)), (case, rb, zb))
    demand(overlap >= 0.55, (case, "glyph-mask Jaccard after ≤1px alignment", overlap))
    return {"chromium_pixels":len(r), "zig_pixels":len(z),
            "chromium_bounds":rb, "zig_bounds":zb, "mask_jaccard_1px":round(overlap,6)}


def render(replay, exe, a, routes, args=(), reject=False, case=""):
    with TemporaryDirectory(prefix="preview-zig-") as name:
        tmp = Path(name)
        with serve(routes) as (port, wire):
            cmd = [str(exe),str(port),*BASE,"--document-path",PAGE,"--capture-origin",CAPTURE_ORIGIN,
                   "--capture-sheet",CSS,"--font-regular",str(a.font_regular),"--font-bold",str(a.font_bold),*args]
            rc, raw, stderr = replay.proc(cmd,tmp,timeout=15)
        if reject:
            match = replay.DIAGNOSTIC.search(stderr)
            demand(rc == 1 and not raw and match is not None and wire in ([], WIRE[:1], WIRE),
                   (case, rc, len(raw), match, wire))
            return {"exit":rc,"stdout_bytes":0,"error":match[1].decode(),"wire":wire}, None
        demand(rc == 0 and not stderr and wire == WIRE, (case, rc, len(raw), stderr, wire))
        snap = json.loads(raw)
        demand([snap["viewport"]["width"],snap["viewport"]["height"]] == list(SIZE)
               and snap["actions"] == [], case+": snapshot contract")
        svg = snap["svg"]
        svg_nodes = replay.verify_svg(svg)
        save = tmp/"frame.svg"
        save.write_text(svg)
        raster = tmp/"frame.png"
        rr, _, _ = replay.proc([str(a.inkscape),str(save),"--batch-process","--export-area-page","--export-type=png",
                    "--export-width=420","--export-height=260",f"--export-filename={raster}"],tmp,timeout=15)
        demand(rr == 0 and raster.is_file(), case+": raster")
        data = raster.read_bytes()
        return {"wire":wire,"snapshot_sha256":sha(raw),"svg_sha256":sha(svg.encode()),
                "svg_nodes":svg_nodes,"rgb_sha256":sha(replay.rgb(data).tobytes())}, data


def main():
    p = ArgumentParser(description=__doc__)
    for name in ("fixture-dir","replay","font-regular","font-bold","chromium","output"):
        p.add_argument("--"+name,type=lambda v:Path(v).absolute(),required=True)
    p.add_argument("--candidate",type=lambda v:Path(v).absolute())
    p.add_argument("--candidate-sha256")
    p.add_argument("--baseline",type=lambda v:Path(v).absolute())
    p.add_argument("--baseline-sha256",default=BASELINE)
    p.add_argument("--replay-sha256",default=REPLAY)
    p.add_argument("--inkscape",type=lambda v:Path(v).absolute(),default=Path("/usr/bin/inkscape"))
    p.add_argument("--references-only",action="store_true")
    p.add_argument("--images-dir",type=lambda v:Path(v).absolute())
    a = p.parse_args()
    demand(a.references_only or (a.candidate and a.candidate_sha256 and a.baseline), "Pinned candidate and baseline required")
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    resource.setrlimit(resource.RLIMIT_STACK,(8388608,8388608))
    demand(digest(a.font_regular)==FONT_R and digest(a.font_bold)==FONT_B, "Font digests")
    replay = load_replay(a.replay,a.replay_sha256)
    src = {name:(a.fixture_dir/name).read_bytes() for name in PINS}
    demand({name:sha(data) for name,data in src.items()} == PINS, "Exact fixture digests")
    chrome = chrome_reference(a.chromium,src,a.font_regular)
    chrome_empty = replay.rgb(src["load.png"])
    ring = ring_pixels(chrome_empty)
    field = rect_points(INTERIOR)
    demand(len(ring) == RING_COUNT and not inks(chrome_empty,field), "Chromium empty control")
    demand(replay.rgb(chrome["accent"]).tobytes()==replay.rgb(src["back.png"]).tobytes(), "Exact original Back RGB")
    report = {"scope":"Exact passive seeded Zig paint vs Chromium real input; no interaction/site/standards credit",
              "fixture_pins":PINS,"replay_sha256":a.replay_sha256,"chromium_sha256":CHROMIUM,
              "font_sha256":[FONT_R,FONT_B],"chromium":{},"zig":{},"refusals":{}}
    if a.images_dir:
        a.images_dir.mkdir(exist_ok=True)
    for tag, raw in chrome.items():
        image = replay.rgb(raw)
        diff = changed(chrome_empty,image)
        demand(diff and diff <= field and ring_pixels(image)==ring, (tag,"Chromium paint containment"))
        report["chromium"][tag] = {"value":VALUES[tag],"rgb_sha256":sha(image.tobytes()),
                                    "ink_bounds":bounds(inks(image,field)),"wire":WIRE}
        if a.images_dir:
            (a.images_dir/("chrome-"+tag+".png")).write_bytes(raw)
    if not a.references_only:
        demand(digest(a.candidate)==a.candidate_sha256, "Candidate executable digest")
        demand(digest(a.baseline)==a.baseline_sha256, "Baseline executable digest")
        report.update(candidate_sha256=a.candidate_sha256,baseline_sha256=a.baseline_sha256)
        rendered = {}
        for profile in ("named","unnamed"):
            app = assets(src,profile)
            doc = PINS[profile+".html"]
            flag = ("--owned-form-value",doc,"query")
            baseline, bimg = render(replay,a.baseline,a,app,case=profile+": baseline")
            ordinary, oimg = render(replay,a.candidate,a,app,case=profile+": ordinary")
            empty, eimg = render(replay,a.candidate,a,app,(*flag,""),case=profile+": explicit empty")
            for key in ("snapshot_sha256","svg_sha256","rgb_sha256"):
                demand(baseline[key]==ordinary[key]==empty[key], (profile,"Empty/no-option baseline drift",key))
            before = replay.rgb(oimg)
            demand(not inks(before,field) and ring_pixels(before)==ring, profile+": empty paint")
            report["zig"][profile] = {"baseline":baseline,"ordinary":ordinary,"empty":empty}
            rendered[profile] = {}
            for tag,value in VALUES.items():
                if profile=="unnamed" and tag!="accent":
                    continue
                entry, raw = render(replay,a.candidate,a,app,(*flag,value),case=profile+":"+tag)
                image = replay.rgb(raw)
                diff = changed(before,image)
                demand(diff and diff <= field and ring_pixels(image)==ring,(profile,tag,"Zig paint containment",bounds(diff)))
                entry.update(glyph=glyph_proof(image,replay.rgb(chrome[tag]),profile+":"+tag),changed_pixels=len(diff))
                rendered[profile][tag] = image
                report["zig"][profile][tag] = entry
                if a.images_dir:
                    (a.images_dir/("zig-"+profile+"-"+tag+".png")).write_bytes(raw)
        demand(rendered["named"]["accent"].tobytes()==rendered["unnamed"]["accent"].tobytes(),
               "Submitter name altered typed paint")
        got = {k:bounds(inks(im,field)) for k,im in rendered["named"].items()}
        ref = {k:v["ink_bounds"] for k,v in report["chromium"].items()}
        for other in ("collapsed","decoded"):
            zd = got["literal_spaces"][2]-got[other][2]
            rd = ref["literal_spaces"][2]-ref[other][2]
            demand(zd>0 and rd>0 and abs(zd-rd)<=2, (other, "Bound literal glyph-advance delta", rd, zd))
        accent_delta = changed(rendered["named"]["accent"],rendered["named"]["ascii"])
        demand(accent_delta and accent_delta <= rect_points((24,32,50,56)), bounds(accent_delta))
        app = assets(src,"named")
        good = PINS["named.html"]
        invalid = {
            "other_document_sha":((PINS["unnamed.html"],"query",VALUES["accent"]), "OwnedFormValueDocumentMismatch"),
            "bad_sha":(("f"*63,"query",VALUES["accent"]), "InvalidOwnedFormValueDigest"),
            "invalid_id":((good,"query 1",VALUES["accent"]), "InvalidOwnedFormValueId"),
            "wrong_target":((good,"nonexistent",VALUES["accent"]), "UnsupportedOwnedFormValueBinding"),
            "submit_target":((good,"go",VALUES["accent"]), "UnsupportedOwnedFormValueBinding"),
            "newline":((good,"query","before\nafter"), "InvalidOwnedFormValue"),
            "control":((good,"query","before\x1fafter"), "InvalidOwnedFormValue"),
            "utf8":((good,"query",b"bad\xc3("), "InvalidOwnedFormValue"),
            "overlong":((good,"query","a"*257), "InvalidOwnedFormValue"),
            "too_wide":((good,"query","W"*40), None),
        }
        for name,(params,code) in invalid.items():
            result, _ = render(replay,a.candidate,a,app,("--owned-form-value",*params),reject=True,case=name)
            demand(result["wire"] == ([] if name == "bad_sha" else WIRE), (name,result))
            demand(code is None or result["error"]==code, (name,result))
            report["refusals"][name] = result
        # Negative fixtures are explicitly altered only to exercise policy
        # and do not contribute to the balanced, exact-input comparison.
        doc = app[PAGE][1]
        for reject_attr in (b'disabled',b'readonly',b'hidden'):
            changed_doc = doc.replace(b'type="text" name="q" required>', b'type="text" name="q" required '+reject_attr+b'>')
            demand(doc != changed_doc, "authored binding control")
            changed_app = {**app,PAGE:("text/html",changed_doc)}
            flags = ("--owned-form-value",sha(changed_doc),"query",VALUES["accent"])
            name = reject_attr.decode()
            result, _ = render(replay,a.candidate,a,changed_app,flags,reject=True,case=name)
            demand(result["wire"]==WIRE and result["error"]=="UnsupportedOwnedFormValueBinding",(name,result))
            report["refusals"][name] = result
        changed_app = {**app,CSS:("text/css",app[CSS][1]+b'#query{display:none}')}
        result, _ = render(replay,a.candidate,a,changed_app,("--owned-form-value",good,"query",VALUES["accent"]),
                           reject=True,case="css_hidden")
        demand(result["wire"]==WIRE,("css_hidden",result))
        report["refusals"]["css_hidden"] = result
    with a.output.open("x",encoding="utf-8") as f:
        json.dump(report,f,sort_keys=True,indent=2,ensure_ascii=False)
        f.write("\n")


if __name__ == "__main__":
    main()
