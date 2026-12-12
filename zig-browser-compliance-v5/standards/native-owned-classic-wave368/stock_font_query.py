"""Compare linked CSS @supports true and false branches against pinned Chrome.

Same caller-supplied shipping binary and actual CSS intake, no JS or network
assets.  The only permitted SVG scene is two known opaque integral rectangles.
"""
import argparse, hashlib, io, itertools, json, os, subprocess, tempfile, threading
import xml.etree.ElementTree as ET
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from PIL import Image
from playwright.sync_api import sync_playwright

sha = lambda data: hashlib.sha256(data).hexdigest()
CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGIN = "https://example.test"
HTML = b'<!doctype html><html><head><link rel="stylesheet" href="/test.css"></head><body><div></div></body></html>'
STYLE = 'body{margin:0}div{width:32px;height:32px;background-color:#aa2244}'
VIEW = (128, 96)


def cases():
    axes = ("weight", "style", "small-caps", "position", "oblique-only")
    for n in (1, 2, 3):
        for words in itertools.permutations(axes, n):
            yield "font-synthesis:" + " ".join(words)
    for prop in ("weight", "style", "small-caps", "position"):
        for value in ("auto", "none", "oblique-only", "inherit", "initial", "unset"):
            yield "font-synthesis-" + prop + ":" + value
    for special in ("none", "weight weight", "auto", "initial", "inherit", "unset",
                    "style /*position*/ weight", "Oblique-Only", "position!important",
                    "weight /**/ POSITION", "weight /*oblique-only*/", "weight none"):
        yield "font-synthesis:" + special
    yield "FoNT-SyNtHeSiS-StYlE:ObLIQue-OnLY"
    yield "FoNT-SyNtHeSiS-PoSiTiOn:NoNe"
    yield "font-synthesis-style:oblique-only !important"
    yield "font-synthesis-weight:none!important"
    yield "font-synthesis-weight:optimistic"


def scene(blob):
    data = json.loads(blob)
    assert data['viewport'] == {'width': VIEW[0], 'height': VIEW[1]} and not data['actions']
    svg = ET.fromstring(data["svg"])
    ns = '{http://www.w3.org/2000/svg}'
    assert svg.tag == ns + 'svg' and svg.attrib == {'viewBox':'0 0 128 96','height':'96','width':'128'}
    assert [e.tag for e in svg] == [ns+'defs', ns+'rect', ns+'rect']
    assert svg[1].attrib == {'width':'128','height':'96','fill':'#ffffff'}
    color = svg[2].attrib["fill"]
    assert color in ('#22aa44', '#aa2244')
    assert svg[2].attrib == {'x':'0.0','y':'0.0','rx':'0.0','height':'32.0','width':'32.0','fill':color,'fill-opacity':'1.00'}
    assert len(svg[1]) == len(svg[2]) == 0
    pixels = Image.new('RGB', VIEW, 'white')
    pixels.paste(color, (0,0,32,32))
    return sha(pixels.tobytes())


def run(args):
    assert sha(args.chromium.read_bytes()) == CHROME
    native = args.renderer.resolve(strict=True)
    original = sha(native.read_bytes())
    expected = ["/", "/test.css"]
    routes = {"/": ("text/html", HTML)}
    web, local = [], []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            local.append(self.path)
            if self.path not in routes:
                self.send_error(404)
                return
            kind, data = routes[self.path]
            self.send_response(200)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    def route(req):
        url = req.request.url
        if url not in [ORIGIN + path for path in expected]:
            req.abort()
            return
        path = url[len(ORIGIN):]
        web.append(path)
        kind, data = routes[path]
        req.fulfill(status=200, body=data, content_type=kind)

    rows = []
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server, sync_playwright() as pw, tempfile.TemporaryDirectory() as tmp:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        chrome = pw.chromium.launch(executable_path=str(args.chromium.resolve()), chromium_sandbox=True)
        page = chrome.new_page(viewport={'width':VIEW[0], 'height':VIEW[1]}, offline=True,
                               service_workers='block', java_script_enabled=False, device_scale_factor=1)
        page.route('**/*', route)
        for test, negate in itertools.product(cases(), (False, True)):
            condition = ('not ' if negate else '') + '(' + test + ')'
            css = (STYLE + '@supports ' + condition + '{div{background-color:#22aa44}}').encode()
            routes["/test.css"] = ("text/css", css)
            web.clear()
            local.clear()
            assert page.goto(ORIGIN + '/', wait_until='load').ok
            ref = Image.open(io.BytesIO(page.screenshot())).convert('RGB')
            assert web == expected and ref.size == VIEW
            cmd = [str(native), str(server.server_port), '--certify-static', '--fixed-first-frame',
                   '--standards-body-flow', '--viewport', '128', '96', '--document-path', '/',
                   '--capture-origin', ORIGIN, '--capture-sheet', '/test.css']
            result = subprocess.run(cmd, capture_output=True, timeout=10, cwd=tmp,
                                    env={'PATH':'/usr/bin:/bin','HOME':tmp,'LC_ALL':'C.UTF-8'})
            assert local == expected
            if result.returncode:
                assert not result.stdout
            zig = None if result.returncode else scene(result.stdout)
            rows.append({'condition':condition, 'css':sha(css), 'chrome':sha(ref.tobytes()), 'zig':zig,
                         'error':result.stderr.decode().strip() if result.returncode else None})
        chrome.close()
        server.shutdown()
        thread.join()
    assert sha(native.read_bytes()) == original
    mismatches = [x['condition'] for x in rows if x['zig'] and x['zig'] != x['chrome']]
    held = [x['condition'] for x in rows if x['zig'] is None]
    summary = dict(chrome=CHROME, renderer=original, html=sha(HTML), total=len(rows),
                   exact=len(rows)-len(mismatches)-len(held), mismatches=mismatches, held=held)
    args.output.write_text(json.dumps(dict(summary=summary, rows=rows), indent=2)+'\n')
    print(json.dumps(summary))
    if not args.measure:
        assert not mismatches and not held


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('--renderer', type=Path, required=True)
    p.add_argument('--chromium', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--measure', action='store_true', help='report baseline disagreements without failing')
    run(p.parse_args())
