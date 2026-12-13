#!/usr/bin/env python3
"""Positive product tests for existing operator-enrolled picture geometry.

The Zig capture host fetches its explicit typed pin before it picks the HTML
picture candidate. A matching wire path alone is not evidence of selection.
Each positive requires accepted native geometry and the same body extent
and viewport as a separately authored fixed-size control. No visible raster
parity, general URL resolution or unrestricted network fetch is claimed.
"""
import argparse
from contextlib import contextmanager
from hashlib import file_digest, sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import resource
import struct
import subprocess
import threading
from time import monotonic, sleep

FIXTURES = Path(__file__).resolve().with_name("picture_sizes_product_fixtures")
FIXTURE_SEAL = "9d7d242ff32f62681d0eb3bd23c65fdaba4e49d8e61eb330d1352daaf4e783e4"
DOC, CSS = "/fixture", "/owned.css"
ARCHIVE_ORIGIN = "https://responsive-fixture.invalid"
HEIGHT = 800
INTRINSIC_STYLE_SHA256 = "d7e3a5b58bba68bca1e5ae8c88dd285edabb38f3605203f99cf0c732e13961e0"
CSP = "default-src 'none'; img-src 'self'; style-src 'self'"
CHROMIUM_SHA256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SCHEMA = "picture-sizes-product/1"
WIDTHS = {
    800: {"resolved_css_px": 528, "asset": "/small.png", "pixel_width": 600, "pixel_height": 300,
          "box_width": 394, "box_height": 197, "body_height": 1321},
    1280: {"resolved_css_px": 680, "asset": "/large.png", "pixel_width": 800, "pixel_height": 400,
           "box_width": 634, "box_height": 317, "body_height": 1441},
}


def require(ok, note):
    if not ok:
        raise ValueError(note)


def sha(b):
    return sha256(b).hexdigest()


def file_sha(path):
    with path.open("rb") as f:
        return file_digest(f, "sha256").hexdigest()


def load_fixtures():
    raw = (FIXTURES / "fixtures.json").read_bytes()
    require(sha(raw) == FIXTURE_SEAL, "fixture manifest hash")
    manifest = json.loads(raw)
    rows = {}
    require(set(manifest) == {"auto.html", "fixed-800.html", "fixed-1280.html", "owned.css",
                             "small.png", "large.png"}, "unexpected fixture enrollment")
    for name, pin in manifest.items():
        body = (FIXTURES / name).read_bytes()
        require((len(body), sha(body)) == (pin["length"], pin["sha256"]), ("fixture digest", name))
        if name.endswith(".png"):
            require(body[:16] == b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR", (name, "PNG IHDR"))
            require(list(struct.unpack(">II", body[16:24])) == pin["dimensions"]
                    and body[24:29] == b"\x08\x06\x00\x00\x00", (name, "expected 8-bit RGBA"))
        rows[name] = body

    auto = rows["auto.html"]
    expr = b'sizes="min(66vw, 680px)"'
    require(auto.count(expr) == 1 and auto.count(b"/small.png 600w, /large.png 800w") == 1,
            "first SOURCE signature")
    for view, expect in WIDTHS.items():
        fixed = f'sizes="{expect["resolved_css_px"]}px"'.encode()
        require(auto.replace(expr, fixed) == rows[f"fixed-{view}.html"], ("fixed control", view))
        stored = manifest[expect["asset"][1:]]["dimensions"]
        require(stored == [expect["pixel_width"], expect["pixel_height"]], ("asset dimensions", view))
    return rows, manifest


def transcript(body, stylesheet):
    h = sha256(b"offline-css-image-capture/v1\0")
    for field in (ARCHIVE_ORIGIN.encode(), DOC.encode(), body, stylesheet):
        h.update(struct.pack("<Q", len(field)))
        h.update(field)
    return h.hexdigest()


@contextmanager
def serve(html, stylesheet, pins):
    """Small closed route map. Nothing is forwarded or resolved externally."""
    routes = {DOC: (html, "text/html"), CSS: (stylesheet, "text/css")}
    for path, body in pins.items():
        require(path in {"/small.png", "/large.png"}, ("unenrolled image path", path))
        routes[path] = (body, "image/png")
    events = []
    guard = threading.Lock()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            require(self.client_address[0] == "127.0.0.1", "non-loopback peer")
            row = routes.get(self.path)
            response, mime = row if row else (b"", None)
            code = 200 if row else 404
            with guard:
                events.append({"method": "GET", "path": self.path, "accept": self.headers.get("Accept", ""),
                               "status": code, "size": len(response), "mime": mime})
            self.send_response(code)
            self.send_header("Content-Length", str(len(response)))
            self.send_header("Cache-Control", "no-store")
            if mime:
                self.send_header("Content-Type", mime)
            if self.path == DOC:
                self.send_header("Content-Security-Policy", CSP)
            self.end_headers()
            self.wfile.write(response)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as host:
        worker = threading.Thread(target=host.serve_forever, kwargs={"poll_interval": .03}, daemon=True)
        worker.start()
        try:
            yield host.server_address[1], events
        finally:
            host.shutdown()
            worker.join(3)
            require(not worker.is_alive(), "loopback server did not finish")


def limits():
    resource.setrlimit(resource.RLIMIT_STACK, (8 << 20, 8 << 20))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def installed(exe, all_bytes, manifest, width, mode):
    want = WIDTHS[width]
    asset = want["asset"]
    fixture = "auto.html" if mode == "adaptive" else f"fixed-{width}.html"
    html, stylesheet, png = (all_bytes[p] for p in (fixture, "owned.css", asset[1:]))
    digests = {"document": sha(html), "stylesheet": sha(stylesheet), "image": sha(png),
               "capture": transcript(html, stylesheet)}
    with serve(html, stylesheet, {asset: png}) as (port, events):
        command = [
            str(exe), str(port), "--document-path", DOC, "--capture-origin", ARCHIVE_ORIGIN,
            "--capture-sheet", CSS, "--certify-static", "--fixed-first-frame", "--standards-body-flow",
            "--viewport", str(width), str(HEIGHT), "--capture-image-input", digests["capture"],
            "--expect-picture-png-geometry", asset, digests["image"], str(len(png)),
            str(want["pixel_width"]), str(want["pixel_height"]),
        ]
        p = subprocess.run(command, capture_output=True, timeout=12, preexec_fn=limits,
                           env={"PATH": "/usr/bin:/bin", "LANG": "C.UTF-8", "TZ": "UTC"})
        require(p.returncode == 0 and not p.stderr and p.stdout, (width, mode, p.returncode, p.stderr[:640]))
    events = list(events)
    require([(q["method"], q["path"], q["status"], q["size"], q["mime"]) for q in events] ==
            [("GET", DOC, 200, len(html), "text/html"), ("GET", CSS, 200, len(stylesheet), "text/css"),
             ("GET", asset, 200, len(png), "image/png")], (width, mode, events))
    require((events[-1]["accept"], events[-1]["status"], events[-1]["size"], events[-1]["mime"])
            == ("image/png", 200, manifest[asset[1:]]["length"], "image/png"), (mode, events[-1]))
    frame = json.loads(p.stdout)
    require(frame["schema"] == "zig-styled-browser/1" and frame["viewport"] == {"width": width, "height": HEIGHT}
            and frame["actions"] == [], (width, mode, "unexpected output envelope"))
    body = frame["body_geometry"]
    require((body["x"], body["y"], body["width"], body["height"]) == (0, 0, width, want["body_height"]),
            (width, mode, "unexpected body extent", body))
    cert = frame["certificate"]
    require(cert["document_sha256"] == digests["document"]
            and isinstance(cert["scope"], str) and len(cert["source_sha256"]) == 64, (mode, "certificate"))
    svg = frame["svg"]
    require(svg.startswith("<svg") and "data:image" not in svg and "<image" not in svg,
            (width, mode, "this must remain a geometry-only aperture"))
    return {
        "kind": mode, "fixture": fixture, "inputs": digests, "certificate": cert, "body_geometry": body,
        "static_svg_sha256": sha(svg.encode()), "explicit_enrollment": asset, "wire": events,
        "geometry_pin": [want["pixel_width"], want["pixel_height"]],
        "selected_geometry_product_gate_accepted": True,
        "wire_fetch_initiated_by_html_selection": False,
        "visible_image_raster_verified": False,
    }


def snapshot_geometry(cdp, document_url):
    """Read Chromium's current source and document-coordinate layout metadata."""
    result = cdp.send("DOMSnapshot.captureSnapshot", {"computedStyles": []})
    documents, strings = result["documents"], result["strings"]
    require(len(documents) == 1 and strings[documents[0]["documentURL"]] == document_url,
            "unexpected snapshot document")
    doc = documents[0]
    require(doc.get("scrollOffsetX", 0) == doc.get("scrollOffsetY", 0) == 0,
            "stock geometry must be at the initial scroll position")
    n = doc["nodes"]
    names = [strings[ix].lower() for ix in n["nodeName"]]
    parents, kinds = n["parentIndex"], n["nodeType"]
    require(len(names) == len(parents) == len(kinds), "incomplete snapshot DOM roster")
    bodies = [ix for ix, name in enumerate(names) if kinds[ix] == 1 and name == "body"]
    images = [ix for ix, name in enumerate(names) if kinds[ix] == 1 and name == "img"]
    require(len(bodies) == len(images) == 1, "snapshot must contain the original BODY and sole IMG")
    body, img = bodies[0], images[0]
    parent = parents[img]
    require(parent >= 0 and kinds[parent] == 1 and names[parent] == "picture",
            "snapshot IMG lost the direct PICTURE owner")
    tree = doc["layout"]
    require(len(tree["nodeIndex"]) == len(tree["bounds"]), "incomplete snapshot layout roster")
    def box(ix):
        matching = [r for n, r in zip(tree["nodeIndex"], tree["bounds"]) if n == ix]
        require(len(matching) == 1 and len(matching[0]) == 4, ("missing unique layout box", ix))
        return matching[0]
    rare = n.get("currentSourceURL", {"index": [], "value": []})
    require(len(rare["index"]) == len(rare["value"]), "malformed source URL column")
    candidates = [strings[value] for ix, value in zip(rare["index"], rare["value"]) if ix == img]
    require(len(candidates) <= 1, "ambiguous currentSourceURL for IMG")
    viewport = cdp.send("Page.getLayoutMetrics")["cssLayoutViewport"]
    return {"selected_url": candidates[0] if candidates else "", "css_viewport": [
            viewport["clientWidth"], viewport["clientHeight"], viewport["pageX"], viewport["pageY"]],
            "body": box(body), "image": box(img)}


def expected_chromium_layout(origin, width, witness):
    want = WIDTHS[width]
    if witness == "primary":
        image_width, image_height, extent = want["box_width"], want["box_height"], want["body_height"]
    else:
        require(witness == "intrinsic_proxy", ("unknown witness type", witness))
        image_width = want["resolved_css_px"]
        image_height = image_width * want["pixel_height"] // want["pixel_width"]
        extent = 1124 + image_height
    return {"selected_url": origin + want["asset"], "css_viewport": [width, HEIGHT, 0, 0],
            "body": [0, 0, width, extent], "image": [0, 1124, image_width, image_height]}


def stock(chrome, all_bytes, width, mode, witness):
    from playwright.sync_api import sync_playwright
    want = WIDTHS[width]
    name = "auto.html" if mode == "adaptive" else f"fixed-{width}.html"
    stylesheet_name = {"primary": "owned.css", "intrinsic_proxy": "intrinsic-proxy.css"}[witness]
    html, styles = all_bytes[name], all_bytes[stylesheet_name]
    image = all_bytes[want["asset"][1:]]
    with serve(html, styles, {"/small.png": all_bytes["small.png"], "/large.png": all_bytes["large.png"]}) as (port, events):
        origin = f"http://127.0.0.1:{port}"
        doc_url, image_url = origin + DOC, origin + want["asset"]
        wanted = expected_chromium_layout(origin, width, witness)
        denied = []
        def route(intercept):
            destination = intercept.request.url
            if destination in {origin + p for p in (DOC, CSS, "/small.png", "/large.png", "/favicon.ico")}:
                return intercept.continue_()
            denied.append(destination)
            return intercept.abort()
        with sync_playwright() as pw:
            browser = pw.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                         args=["--disable-background-networking"])
            try:
                context = browser.new_context(viewport={"width": width, "height": HEIGHT},
                                              device_scale_factor=1)
                page = context.new_page()
                page.route("**/*", route)
                cdp = context.new_cdp_session(page)
                with page.expect_event("requestfinished", predicate=lambda r: r.url == origin + CSS and
                                       r.resource_type == "stylesheet", timeout=18000) as loaded_sheet:
                    with page.expect_event("requestfinished", predicate=lambda r: r.url == image_url and
                                           r.resource_type == "image", timeout=18000) as selected:
                        document = page.goto(doc_url, wait_until="load", timeout=12000)
                require(document is not None and document.url == doc_url and document.status == 200 and
                        document.header_value("content-security-policy") == CSP, (mode, witness, "document/CSP"))
                require(sha(document.body()) == sha(html), (mode, witness, "served document"))
                loaded_css = loaded_sheet.value.response()
                require(loaded_css is not None and loaded_css.status == 200 and
                        loaded_css.header_value("content-type") == "text/css" and loaded_css.body() == styles,
                        (mode, witness, "served stylesheet"))
                resource = selected.value.response()
                require(resource is not None and resource.url == image_url and resource.status == 200 and
                        resource.header_value("content-type") == "image/png" and
                        resource.header_value("content-length") == str(len(image)), (mode, witness, "selected image response"))
                data = resource.body()
                require(data == image and struct.unpack(">II", data[16:24])
                        == (want["pixel_width"], want["pixel_height"]), (mode, witness, "authenticated PNG dimensions"))
                deadline = monotonic() + 6
                while True:
                    view = snapshot_geometry(cdp, doc_url)
                    if view == wanted:
                        break
                    require(view["selected_url"] in ("", image_url) and monotonic() < deadline,
                           (mode, witness, "did not reach the exact source and layout after response", view, wanted))
                    sleep(min(.03, max(0, deadline - monotonic())))
            finally:
                browser.close()
    wire = [q for q in events if q["path"] != "/favicon.ico"]
    changes = [DOC, CSS, want["asset"]]
    require(not denied and [q["path"] for q in wire] == changes and
            all(q["status"] == 200 and q["method"] == "GET" for q in wire) and
            [q["size"] for q in wire] == [len(html), len(styles), len(image)], (mode, witness, "stock wire", denied, events))
    return {"witness": witness, "document_sha256": sha(html), "stylesheet_sha256": sha(styles),
            "content_security_policy": CSP, "viewport_and_selection": view, "device_scale_factor_configured": 1,
            "selected_png_sha256": sha(data), "selected_png_dimensions": [want["pixel_width"], want["pixel_height"]],
            "natural_width_getter_observed": False,
            "intrinsic_layout_css_px": view["image"][2:4] if witness == "intrinsic_proxy" else None, "wire": wire}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--native-sha256", required=True)
    p.add_argument("--chromium", type=Path)
    a = p.parse_args()
    exe = a.native.resolve()
    require(file_sha(exe) == a.native_sha256, "native digest does not match approved candidate")
    if a.chromium:
        require(file_sha(a.chromium) == CHROMIUM_SHA256, "stock Chromium digest mismatch")
    all_bytes, manifest = load_fixtures()
    if a.chromium:
        proxy = (FIXTURES / "intrinsic-proxy.css").read_bytes()
        require(sha(proxy) == INTRINSIC_STYLE_SHA256 and proxy != all_bytes["owned.css"],
                "intrinsic proxy stylesheet pin")
        all_bytes["intrinsic-proxy.css"] = proxy
    data = {}
    for width in WIDTHS:
        trial, control = [installed(exe, all_bytes, manifest, width, mode) for mode in ("adaptive", "fixed")]
        require(trial["body_geometry"] == control["body_geometry"]
                and trial["static_svg_sha256"] == control["static_svg_sha256"]
                and trial["certificate"]["document_sha256"] != control["certificate"]["document_sha256"],
                (width, "alternate sizes do not preserve the proved layout"))
        row = {"adaptive": trial, "fixed_control": control}
        if a.chromium:
            row["chromium"] = {
                mode: {witness: stock(a.chromium.resolve(), all_bytes, width, mode, witness)
                       for witness in ("primary", "intrinsic_proxy")}
                for mode in ("adaptive", "fixed")
            }
            for mode, pair in row["chromium"].items():
                primary, proxy = pair["primary"], pair["intrinsic_proxy"]
                require(primary["document_sha256"] == proxy["document_sha256"] and
                        primary["selected_png_sha256"] == proxy["selected_png_sha256"] and
                        primary["stylesheet_sha256"] == sha(all_bytes["owned.css"]) and
                        proxy["stylesheet_sha256"] == INTRINSIC_STYLE_SHA256,
                        (width, mode, "intrinsic proxy must be separate from primary"))
        data[width] = row
    print(json.dumps({"schema": SCHEMA, "native_sha256": a.native_sha256,
                      "chromium_sha256": CHROMIUM_SHA256 if a.chromium else None,
                      "chromium_observation_schema": "cdp-read-only-with-intrinsic-layout-control/1" if a.chromium else None,
                      "scope": "Owned offline image geometry with one explicitly enrolled loopback PNG per run. No visible raster, autonomous fetch or site credit.",
                      "views": data}, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
