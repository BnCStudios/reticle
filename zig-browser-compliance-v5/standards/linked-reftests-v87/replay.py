#!/usr/bin/env python3
"""Byte-exact, script-free WPT reftests with a closed same-origin CSS resource graph."""
from __future__ import annotations

import argparse
import collections
import concurrent.futures
import functools
import gzip
import hashlib
import html.parser
import importlib.util
import io
import json
import re
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urljoin, urlsplit

from PIL import Image
from playwright.sync_api import sync_playwright

WPT = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROMIUM = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGIN = "https://wpt.invalid"
VIEW = (800, 600)
CSP = "default-src 'none'; style-src 'self' 'unsafe-inline'; base-uri 'none'; form-action 'none'"
NON_STATIC_PATH = re.compile(r"(?:^|[/.])(?:headers|sub|https|serviceworker)(?:[./]|$)", re.I)
SUBRESOURCE = re.compile(r"\\|@\s*(?:import|font-face|namespace|document)\b|(?:url|image-set|image|src|paint)\s*\(", re.I)
COMMENT = re.compile(r"/\*(.*?)\*/", re.S)
HTML_TYPE = "text/html; charset=utf-8"
SHEET_TYPE = "text/css; charset=utf-8"


def digest(body):
    return hashlib.sha256(body).hexdigest()


def blob_sha(body):
    return hashlib.sha1(f"blob {len(body)}\0".encode() + body, usedforsecurity=False).hexdigest()


def lint_css(value):
    # Unknown backslash escapes and CSS resource tokens are excluded from
    # admission regardless of whether the transport or CSS parser sees them.
    if SUBRESOURCE.search(COMMENT.sub(" ", value)):
        raise ValueError("non_closed_css")


def closed_href(document, href):
    if not href or not re.fullmatch(r"[a-zA-Z0-9_./-]+\.css", href) or href.startswith("//"):
        raise ValueError("resource_url_not_canonical")
    maybe = urlsplit(urljoin(ORIGIN + "/" + document, href))
    if maybe.scheme != "https" or maybe.netloc != "wpt.invalid" or not maybe.path.startswith("/css/"):
        raise ValueError("resource_outside_css_scope")
    if ".." in maybe.path.split("/") or "//" in maybe.path or NON_STATIC_PATH.search(maybe.path):
        raise ValueError("resource_not_local_static_path")
    return maybe.path[1:]


class ClosedDocument(html.parser.HTMLParser):
    def __init__(self, path, helper):
        super().__init__(convert_charrefs=True)
        self.host = helper.StaticHTML()
        self.helper = helper
        self.path = path
        self.links = []

    def handle_starttag(self, tag, attrs):
        data = dict(attrs)
        if tag == "link" and (data.get("rel") or "").lower() == "stylesheet":
            if len(attrs) != len(data) or set(data) - {"rel", "href", "media", "type"} or data.get("type") not in (None, "text/css"):
                raise ValueError("stylesheet_link_attributes")
            self.links.append(closed_href(self.path, data.get("href")))
            return
        # Comments are valid CSS trivia. Strip only in certification checks;
        # original bytes, including the comments, go to both engines.
        if data.get("style") is not None:
            lint_css(data["style"])
            attrs = [(k, COMMENT.sub(" ", v) if k == "style" else v) for k, v in attrs]
        if tag == "meta" and any(k == "http-equiv" for k, _ in attrs):
            raise ValueError("unexpected_http_equiv")
        self.host.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        self.host.handle_endtag(tag)

    def handle_decl(self, decl):
        self.host.handle_decl(decl)

    def handle_pi(self, data):
        self.host.handle_pi(data)

    def handle_data(self, data):
        if self.host.style:
            lint_css(data)
            data = COMMENT.sub(" ", data)
        self.host.handle_data(data)


def choose(source, metadata, scout, prior):
    path = metadata.resolve()
    raw = subprocess.check_output(["git", "-C", str(path), "ls-tree", "-rz", WPT, "css"])
    entries = {}
    for line in filter(None, raw.split(b"\0")):
        mode_type_sha, name = line.split(b"\t", 1)
        mode, kind, sha = mode_type_sha.decode().split()
        if mode == "100644" and kind == "blob":
            entries[name.decode()] = sha

    def pinned(name):
        p = source / name
        if name not in entries or p.is_symlink() or not p.is_file() or p.stat().st_size > 1048576:
            raise ValueError("non_pinned_resource_or_document")
        b = p.read_bytes()
        if blob_sha(b) != entries[name]:
            raise ValueError("pin_mismatch")
        return b

    @functools.lru_cache(maxsize=8192)
    def closure(name):
        if NON_STATIC_PATH.search(name) or not name.endswith((".html", ".htm")) or name+".headers" in entries:
            return None, "non_html_or_fixture_headers"
        try:
            b = pinned(name)
            if b"\0" in b:
                raise ValueError("null_in_document")
            d = ClosedDocument(name, scout)
            d.feed(b.decode("utf-8"))
            d.close()
            if d.host.rejected:
                raise ValueError(d.host.rejected)
            links = list(dict.fromkeys(d.links))
            if len(links) > 8:
                raise ValueError("too_many_links")
            for link in links:
                if link+".headers" in entries:
                    raise ValueError("css_headers")
                lint_css(pinned(link).decode("utf-8-sig"))
            return {k: entries[k] for k in [name, *links]}, None
        except (ValueError, UnicodeError, OSError) as exc:
            return None, str(exc)

    sys.path.insert(0, str(metadata/"tools"))
    import localpaths  # WPT's pinned vendored module path setup
    from manifest.sourcefile import SourceFile
    blocked = collections.Counter()
    rows = []
    for name, pin in entries.items():
        if not name.endswith((".html",".htm")) or NON_STATIC_PATH.search(name):
            continue
        try:
            # This quick scan is only a prefilter. The pinned WPT manifest
            # parser determines the exact test and reference URL/operator.
            prefix = pinned(name)
            if not re.search(rb'rel\s*=\s*["\']?(?:mis)?match\b', prefix, re.I):
                continue
            kind, variants = SourceFile(str(source), name, "/", hash=pin, contents=prefix).manifest_items()
        except (AssertionError, ValueError, TypeError, OSError, UnicodeError):
            blocked["classification"] += 1
            continue
        if kind != "reftest":
            continue
        for item in variants:
            if item.url in prior or scout.source_path(item.url) != name or len(item.references) != 1 or item.to_json()[-1]:
                blocked["not_closed_single_variant"] += 1
                continue
            raw_ref, relation = item.references[0]
            ref = scout.source_path(raw_ref)
            if not ref or ref == name or relation not in {"==", "!="}:
                blocked["reference_identity"] += 1
                continue
            left, le = closure(name)
            right, re_ = closure(ref)
            if not left or not right:
                blocked[le or re_] += 1
                continue
            if len(left) == len(right) == 1:
                blocked["no_linked_stylesheet"] += 1
                continue
            # Reject a non-leaf reference; don't assume its own relations.
            rb = pinned(ref)
            if re.search(rb'rel\s*=\s*["\']?(?:mis)?match\b', rb, re.I):
                blocked["non_leaf_reference"] += 1
                continue
            rows.append({"id":item.url,"test":{"path":name,"resources":left},"reference":{"path":ref,"resources":right},"relation":relation})
    assert len(rows) == len({r["id"] for r in rows})
    return rows, blocked


def routes(source, side):
    out = {}
    for p, pin in side["resources"].items():
        b = (source/p).read_bytes()
        if blob_sha(b) != pin:
            raise ValueError("source_blob_changed")
        out["/"+p] = (HTML_TYPE if p == side["path"] else SHEET_TYPE, b)
    return out


def probe_server():
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            # Each thread gets its own root URL by way of its own loopback
            # server. All authored document and CSS paths remain unchanged.
            get = self.server.resources.get(self.path)
            self.server.requests.append(self.path)
            if get is None:
                self.send_error(404)
                return
            mime, data = get
            self.send_response(200)
            self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(data)))
            self.send_header("Connection","close")
            self.end_headers()
            self.wfile.write(data)
    return Handler


def native(side, lane, source, binary, raster, png=False):
    body = routes(source,side)
    path = "/"+side["path"]
    args = ["--document-path", path, "--capture-origin", ORIGIN, "--certify-static",
            "--standards-body-flow", "--viewport", *map(str,VIEW)]
    snapshot = lane == "recovered" and len(body) == 1
    if snapshot:
        args = ["--certify-static", "--standards-body-flow", "--recover-static-html", "--viewport", *map(str, VIEW)]
    elif lane == "recovered":
        args.extend(("--http-html-bytes", "--recover-static-html"))
    elif lane == "fixed":
        args.append("--fixed-first-frame")
    elif lane == "bytes":
        args.append("--http-html-bytes")
    for link, (mime, _) in body.items():
        if mime == SHEET_TYPE:
            args.extend(("--capture-sheet",link))
    # Text rendering remains exact only if the supplied trusted font result
    # matches Chromium on both complete original pages.
    font = Path("/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf")
    if font.is_file() and digest(font.read_bytes()) == "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d":
        args.extend(("--font-regular",str(font)))
    if snapshot:
        p = subprocess.run([str(binary),"snapshot",*args],input=body[path][1],capture_output=True,timeout=12)
        requests = [path]
    else:
        s = ThreadingHTTPServer(("127.0.0.1",0),probe_server())
        s.resources, s.requests = body, []
        worker = threading.Thread(target=s.serve_forever, kwargs={"poll_interval":.01},daemon=True)
        worker.start()
        try:
            p = subprocess.run([str(binary),str(s.server_port),*args],capture_output=True,timeout=12)
        finally:
            s.shutdown(); s.server_close(); worker.join()
        requests = s.requests
    if any(req not in body for req in requests):
        return {"status":"not_closed","requests":requests}
    if p.returncode:
        text = p.stderr.decode("utf-8",errors="replace")
        m = re.findall(r"zig-styled-browser:\s+(\w+)",text)
        inn = re.search(r"normalized rule (\d+), byte \d+: (\w+)",text)
        return {"status":"refused" if not p.stdout and p.returncode==1 else "execution_failure",
                "reason":m[-1] if m else "not_reported","normalized":inn.groups() if inn else None}
    if set(requests) != set(body):
        return {"status":"incomplete_resources","requests":requests}
    if not png:
        return {"status":"rendered"}
    snap=json.loads(p.stdout)
    if [snap["viewport"]["width"],snap["viewport"]["height"]] != list(VIEW):
        raise ValueError("snapshot_viewport_mismatch")
    with tempfile.TemporaryDirectory(prefix="wpt-svg-") as d:
        svg=Path(d)/"frame.svg"; paint=Path(d)/"pixels.png"
        svg.write_text(snap["svg"])
        subprocess.run([str(raster),str(svg),"--batch-process","--export-area-page",
                        f"--export-width={VIEW[0]}",f"--export-height={VIEW[1]}",
                        f"--export-filename={paint}"],check=True,capture_output=True,timeout=12)
        return image_digest(paint.read_bytes())


def image_digest(png):
    with Image.open(io.BytesIO(png)) as i:
        rgb=i.convert("RGB")
        assert rgb.size==VIEW
        return {"status":"rendered","rgb":digest(rgb.tobytes()),"nonuniform":rgb.getcolors(1) is None}


def chromium(browser, source, side):
    body=routes(source,side)
    got=set()
    blocked=[]
    context=browser.new_context(offline=True,java_script_enabled=False,service_workers="block",
        viewport=dict(zip(("width","height"),VIEW)),device_scale_factor=1,locale="en-US",timezone_id="UTC")
    def request(r):
        u=r.request.url
        route=u[len(ORIGIN):] if u.startswith(ORIGIN+"/") else None
        if r.request.method=="GET" and route in body:
            mime, data=body[route]
            got.add(route)
            r.fulfill(status=200,headers={"Content-Type":mime,"Content-Security-Policy":CSP},body=data)
        else:
            blocked.append(u)
            r.abort()
    try:
        context.route("**/*",request)
        page=context.new_page()
        response=page.goto(ORIGIN+"/"+side["path"],wait_until="load",timeout=8000)
        if not response or not response.ok:
            raise ValueError("invalid_navigation")
        png=page.screenshot(timeout=6000)
        if blocked or got!=set(body):
            return {"status":"reference_not_closed","blocked":blocked,"requested":sorted(got)}
        return image_digest(png)
    finally:
        context.close()


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("wpt","wpt-git","helper","prior","renderer","chromium","out"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--rasterizer",type=Path,default=Path("/usr/bin/inkscape"))
    p.add_argument("--jobs",type=int,default=6,choices=range(1,9))
    p.add_argument("--inventory",type=Path)
    p.add_argument("--include-recovered",action="store_true")
    a=p.parse_args()
    assert digest(a.chromium.read_bytes())==CHROMIUM
    spec=importlib.util.spec_from_file_location("wpt_linked_source",a.helper)
    helper=importlib.util.module_from_spec(spec);spec.loader.exec_module(helper)
    prior=json.loads(a.prior.read_bytes())
    assert prior["revision"]==WPT and prior["denominator"]==40514
    rows,rejected=choose(a.wpt,a.wpt_git,helper,set(prior["verified_urls"]))
    if a.inventory:
        a.inventory.write_text(json.dumps({"revision":WPT,"rows":rows,"enumeration_exclusions":rejected},sort_keys=True)+"\n")
    print("closed uncredited linked pairs",len(rows),"from",len({r["id"].split("/")[2] for r in rows}),"families",flush=True)
    a.renderer=a.renderer.resolve()
    lanes=("bytes","fixed","recovered") if a.include_recovered else ("bytes","fixed")
    def assess(row):
        outcomes={}
        for lane in lanes:
            pair={s:native(row[s],lane,a.wpt,a.renderer,a.rasterizer) for s in ("test","reference")}
            outcomes[lane]=pair
        return {**row,"native":outcomes}
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool:
        measured=list(pool.map(assess,rows))
    fresh=[]
    for row in measured:
        admitted=[mode for mode,pair in row["native"].items() if all(x["status"]=="rendered" for x in pair.values())]
        if admitted:
            fresh.append((row,admitted))
    print("native admitted",len(fresh),"of",len(rows),flush=True)
    def raster(item):
        row,lanes=item
        return row,{mode:{s:native(row[s],mode,a.wpt,a.renderer,a.rasterizer,png=True) for s in ("test","reference")} for mode in lanes}
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool:
        rastered=list(pool.map(raster,fresh))
    wins=[]
    with sync_playwright() as w:
        b=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
        for row,images in rastered:
            row["rastered_native"]=images
            ref={s:chromium(b,a.wpt,row[s]) for s in ("test","reference")}
            row["chromium"]=ref
            if not all(x["status"]=="rendered" for x in ref.values()) or not any(x["nonuniform"] for x in ref.values()):
                continue
            if (ref["test"]["rgb"]==ref["reference"]["rgb"]) != (row["relation"]=="=="):
                continue
            modes=[]
            exact=[]
            for mode, sides in images.items():
                if not all(x["status"] == "rendered" for x in sides.values()) or not any(x["nonuniform"] for x in sides.values()):
                    continue
                if (sides["test"]["rgb"] == sides["reference"]["rgb"]) != (row["relation"] == "=="):
                    continue
                # The existing static corpus scores equality of the original
                # WPT pair in each engine, not font raster parity. For !=,
                # require both endpoints to be individually cross-engine exact.
                if sides == ref:
                    exact.append(mode)
                if row["relation"] == "==" or sides == ref:
                    modes.append(mode)
            if modes:
                row["verified_profiles"]=modes
                row["cross_engine_exact_profiles"]=exact
                wins.append(row["id"])
        b.close()
    out={"revision":WPT,"denominator":40514,"prior_sha256":digest(a.prior.read_bytes()),
        "renderer_sha256":digest(a.renderer.read_bytes()),"chromium_sha256":CHROMIUM,"closed_pairs":len(rows),
        "enumeration_exclusions":rejected,"admitted_pairs":len(fresh),"new_verified_ids":sorted(wins),"rows":measured}
    a.out.write_bytes(gzip.compress((json.dumps(out,sort_keys=True,separators=(",",":"))+"\n").encode(),mtime=0))
    print("new exact-original variants meeting upstream relation",len(wins),flush=True)


if __name__=="__main__":
    main()
