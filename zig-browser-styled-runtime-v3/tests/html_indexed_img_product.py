#!/usr/bin/env python3
"""Exact ordinary loopback image fixture, with independently composed pixels.

The shipping Zig CLI emits its ordinary SVG frame from locally decoded image
data. Pinned Inkscape presents only that generated SVG, never the source HTML
or original PNG. Chromium loads the unchanged HTML/CSS/PNG independently.
Both must satisfy the authored color witnesses and exact viewport pixels.
"""
import argparse
import base64
from contextlib import contextmanager
from hashlib import file_digest, sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import resource
import subprocess
from tempfile import TemporaryDirectory
import threading
import xml.etree.ElementTree as ET

FIXTURE = Path(__file__).with_name("html_indexed_img_fixture")
MANIFEST = "6fbb6cfedd0b714a13634d88ab259c591ce36d6e284a1c1a32f17cc51e4012d7"
CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
INKSCAPE = "a1db427b1666d73e477a841b925f2bc44185623cd178cd007f6da3ca8ab4c873"
ORIGIN = "https://responsive-fixture.invalid"
CSP = "default-src 'none'; img-src 'self'; style-src 'self'"
DOC, SHEET, PNG = "/fixture", "/owned.css", "/small.png"
MEDIA = {DOC: "text/html", SHEET: "text/css", PNG: "image/png"}
FILE = {DOC: "page.html", SHEET: "owned.css", PNG: "small.png"}
VIEWS = ((80, 52), (96, 64))
X, Y, W, H = 6, 4, 16, 12
BACKDROP, RED, BLUE = (35, 92, 104), (232, 52, 76), (43, 91, 241)
NS = "{http://www.w3.org/2000/svg}"
PNG_DATA = "data:image/png;base64,"


def check(predicate, name):
    if not predicate:
        raise ValueError(name)


def sha(b):
    return sha256(b).hexdigest()


def file_sha(p):
    with p.open("rb") as r:
        return file_digest(r, "sha256").hexdigest()


def limits():
    resource.setrlimit(resource.RLIMIT_STACK, (8 << 20, 8 << 20))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def fixtures():
    manifest = (FIXTURE / "manifest.json").read_bytes()
    check(sha(manifest) == MANIFEST, "fixture manifest changed")
    pins = json.loads(manifest)
    check(set(pins) == set(FILE.values()), "fixture roster changed")
    result = {route: (FIXTURE / filename).read_bytes() for route, filename in FILE.items()}
    check(all(sha(result[path]) == pins[name] for path, name in FILE.items()), "fixture sha mismatch")
    return result


def transcript(files):
    h = sha256(b"offline-css-image-capture/v1\0")
    for field in (ORIGIN.encode(), DOC.encode(), files[DOC], files[SHEET]):
        h.update(len(field).to_bytes(8, "little"))
        h.update(field)
    return h.hexdigest()


@contextmanager
def served(files):
    events = []
    lock = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            check(self.client_address[0] == "127.0.0.1", "non-loopback peer")
            body = files.get(self.path)
            kind = MEDIA.get(self.path)
            status = 200 if body is not None else 404
            with lock:
                events.append((self.path, status, kind, len(body or b""), self.headers.get("Accept")))
            self.send_response(status)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body or b"")))
            if kind:
                self.send_header("Content-Type", kind)
            if self.path == DOC:
                self.send_header("Content-Security-Policy", CSP)
            self.end_headers()
            if body:
                self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        worker = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .03}, daemon=True)
        worker.start()
        try:
            yield server.server_port, events
        finally:
            server.shutdown()
            worker.join(3)
            check(not worker.is_alive(), "fixture worker did not stop")


def assert_wire(events, files):
    wire = [row for row in events if row[0] != "/favicon.ico"]
    check([row[:4] for row in wire] == [(p, 200, MEDIA[p], len(files[p])) for p in (DOC, SHEET, PNG)],
          ("unexpected exact-resource wire", wire))
    return wire


def stock_layout(cdp, doc, png, width, height):
    page = cdp.send("DOMSnapshot.captureSnapshot", {"computedStyles": []})
    text = page["strings"]
    documents = page["documents"]
    check(len(documents) == 1 and text[documents[0]["documentURL"]] == doc, "original stock document")
    current = documents[0]
    nodes = current["nodes"]
    names = [text[i].lower() for i in nodes["nodeName"]]
    bodies = [i for i, n in enumerate(names) if n == "body" and nodes["nodeType"][i] == 1]
    images = [i for i, n in enumerate(names) if n == "img" and nodes["nodeType"][i] == 1]
    check(len(images) == len(bodies) == 1 and nodes["parentIndex"][images[0]] == bodies[0], "sole direct IMG")
    table = current["layout"]
    box = [b for i, b in zip(table["nodeIndex"], table["bounds"]) if i == images[0]]
    body_box = [b for i, b in zip(table["nodeIndex"], table["bounds"]) if i == bodies[0]]
    selected = nodes["currentSourceURL"]
    srcs = [text[v] for i, v in zip(selected["index"], selected["value"]) if i == images[0]]
    view = cdp.send("Page.getLayoutMetrics")["cssLayoutViewport"]
    check([view[k] for k in ("clientWidth", "clientHeight", "pageX", "pageY")] == [width, height, 0, 0] and
          box == [[X, Y, W, H]] and body_box == [[0, 0, width, Y+H]] and srcs == [png],
          ("stock DOM and layout", box, body_box, srcs, view))
    return {"image_box": box[0], "body_box": body_box[0], "selection": srcs[0]}


def chromium(chrome, files, width, height):
    from playwright.sync_api import sync_playwright
    with served(files) as (port, events):
        origin = f"http://127.0.0.1:{port}"
        doc, css, png = [origin + p for p in (DOC, SHEET, PNG)]
        denied = []
        def route(r):
            if r.request.url in {doc, css, png, origin + "/favicon.ico"}:
                return r.continue_()
            denied.append(r.request.url)
            return r.abort()
        with sync_playwright() as play:
            browser = play.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                           args=["--disable-background-networking"])
            try:
                ctx = browser.new_context(viewport={"width": width, "height": height}, device_scale_factor=1,
                                          java_script_enabled=False, service_workers="block")
                ctx.route("**/*", route)
                page = ctx.new_page()
                cdp = ctx.new_cdp_session(page)
                with page.expect_event("requestfinished", predicate=lambda r: r.url == css and
                                       r.resource_type == "stylesheet", timeout=12000) as c:
                    with page.expect_event("requestfinished", predicate=lambda r: r.url == png and
                                           r.resource_type == "image", timeout=12000) as i:
                        response = page.goto(doc, wait_until="load", timeout=12000)
                for resp, path in ((response, DOC), (c.value.response(), SHEET), (i.value.response(), PNG)):
                    check(resp is not None and resp.status == 200 and resp.url == origin + path
                          and resp.header_value("content-type") == MEDIA[path] and resp.body() == files[path],
                          ("stock response bytes", path))
                check(response.header_value("content-security-policy") == CSP, "original stock CSP")
                layout = stock_layout(cdp, doc, png, width, height)
                screenshot = page.screenshot(timeout=12000)
            finally:
                browser.close()
    check(not denied, ("stock requested an unapproved route", denied))
    return screenshot, layout, assert_wire(events, files)


def indexed_pixel(x, y):
    return RED if 1 <= x <= 6 and 2 <= y <= 9 else BLUE if 10 <= x <= 14 and 2 <= y <= 9 else None


def native(binary, presenter, files, width, height):
    from PIL import Image
    with served(files) as (port, events), TemporaryDirectory() as tmp:
        cmd = [str(binary), str(port), "--document-path", DOC, "--capture-origin", ORIGIN,
               "--capture-sheet", SHEET, "--capture-image-input", transcript(files),
               "--expect-image-png", PNG, sha(files[PNG]), str(len(files[PNG])),
               "--certify-static", "--fixed-first-frame", "--standards-body-flow",
               "--viewport", str(width), str(height)]
        env = {"PATH": "/usr/bin:/bin", "HOME": tmp, "LANG": "C.UTF-8", "TZ": "UTC"}
        child = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, timeout=15, cwd=tmp,
                               env=env, preexec_fn=limits)
        check(child.returncode == 0 and not child.stderr, ("native CLI", child.returncode, child.stderr[:700]))
        frame = json.loads(child.stdout)
        check(frame["schema"] == "zig-styled-browser/1" and not frame["actions"] and
              frame["viewport"] == {"width":width, "height":height} and
              frame["body_geometry"] == {"x":0,"y":0,"width":width,"height":Y+H} and
              frame["certificate"]["document_sha256"] == sha(files[DOC]), "native accepted frame")
        svg = frame["svg"]
        root = ET.fromstring(svg)
        arts = root.findall(f".//{NS}image")
        check(root.tag == NS + "svg" and len(arts) == 1 and
              not root.findall(f".//{NS}script"), "native output SVG image roster")
        art = arts[0]
        check(art.attrib.get("data-kind") == "native-html-img-indexed-png" and
              [art.attrib.get(k) for k in ("x", "y", "width", "height")] == list(map(str,(X,Y,W,H))),
              ("native used geometry", art.attrib))
        uri = art.attrib["href"]
        check(uri.startswith(PNG_DATA), "embedded typed tile is not PNG")
        check(all(not name.endswith("href") or (node is art and value == uri) for node in root.iter()
                  for name, value in node.attrib.items()), "output SVG references another resource")
        embedded = base64.b64decode(uri[len(PNG_DATA):], validate=True)
        check(sha(embedded) != sha(files[PNG]), "must not forward the original PNG to the presenter")
        with Image.open(BytesIO(embedded)) as tile:
            check(tile.mode == "RGBA" and tile.size == (W,H), "native tile payload")
            actual = list(tile.get_flattened_data())
            expected = [(*p,255) if (p := indexed_pixel(x,y)) else (0,0,0,0) for y in range(H) for x in range(W)]
            check(actual == expected, "native reconstructed image pixels and alpha")
        src, dest = Path(tmp)/"provided.svg", Path(tmp)/"observed.png"
        src.write_text(svg)
        conversion = subprocess.run([str(presenter), str(src), "--batch-process", "--export-area-page",
                                    "--export-type=png", f"--export-filename={dest}"],
                                   cwd=tmp, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                   timeout=12, preexec_fn=limits)
        check(conversion.returncode == 0, ("native artifact presenter", conversion.stderr[:600]))
        rendered = dest.read_bytes()
    wire = assert_wire(events, files)
    check(wire[-1][4] == "image/png", "native typed PNG Accept")
    return rendered, {"embedded_sha256": sha(embedded), "svg_sha256":sha(svg.encode()),
                      "frame_certificate":frame["certificate"]["source_sha256"], "wire":wire}


def verify_pixels(stock, ours, width, height):
    from PIL import Image
    want = []
    for y in range(height):
        for x in range(width):
            p = indexed_pixel(x-X,y-Y) if X <= x < X+W and Y <= y < Y+H else None
            want.append(p or BACKDROP)
    points = [(8,7), (18,7), (14,7), (5,7), (22,7)]
    checked = []
    for payload in (stock, ours):
        with Image.open(BytesIO(payload)) as source:
            view = source.convert("RGB")
            check(view.size == (width,height) and list(view.get_flattened_data()) == want, "expected full viewport raster")
            checked.append({"pixel_sha256": sha(view.tobytes()),
                            "witnesses": [[x,y,list(view.getpixel((x,y)))] for x,y in points]})
    check(checked[0] == checked[1], "native and stock raster mismatch")
    return checked[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", type=Path, required=True)
    parser.add_argument("--native-sha256", required=True)
    parser.add_argument("--chromium", type=Path, required=True)
    parser.add_argument("--svg-presenter", type=Path, required=True)
    opt = parser.parse_args()
    exe, chrome, presenter = (p.resolve() for p in (opt.native,opt.chromium,opt.svg_presenter))
    check(file_sha(exe) == opt.native_sha256 and file_sha(chrome) == CHROMIUM
          and file_sha(presenter) == INKSCAPE, "renderer/observer digest")
    files = fixtures()
    cases = {}
    for width,height in VIEWS:
        actual, native_record = native(exe,presenter,files,width,height)
        stock, observed, stock_wire = chromium(chrome,files,width,height)
        cases[f"{width}x{height}"] = {"native":native_record,"chromium":observed,"chromium_wire":stock_wire,
                                     "pixels":verify_pixels(stock,actual,width,height)}
    check(file_sha(exe) == opt.native_sha256 and file_sha(chrome) == CHROMIUM
          and file_sha(presenter) == INKSCAPE, "renderer/observer changed")
    print(json.dumps({"schema":"literal-indexed-img-positive-raster/1","fixture_digest":MANIFEST,
                      "native_sha256":opt.native_sha256,"chromium_sha256":CHROMIUM,
                      "presenter_sha256":INKSCAPE,"cases":cases,
                      "native_fetch_initiated_by_html":False},indent=2,sort_keys=True))


if __name__ == "__main__":
    main()
