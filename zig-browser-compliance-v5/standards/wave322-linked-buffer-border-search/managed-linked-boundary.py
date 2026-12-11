"""Verify the ordinary fixed linked rule boundary with no font/image provider."""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
import tempfile
import threading
from PIL import Image
from playwright.sync_api import sync_playwright

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('renderer', type=Path)
p.add_argument('chromium', type=Path)
a = p.parse_args()
sha = lambda data: hashlib.sha256(data).hexdigest()
renderer = a.renderer.resolve()
chromium = a.chromium.resolve()
chromium_sha = sha(chromium.read_bytes())
assert chromium_sha == 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
origin = 'https://example.test'
document = '/fixture'
sheet = '/ordinary.css'
html = b'<!doctype html><link rel=stylesheet href=/ordinary.css><div></div>'
head = b'html,body{margin:0}'
red = b'div{background:red}'
green = b'div{width:24px;height:20px;background:lime}'
transition = b'div{--dur:1s;transition-property:color,background-color,opacity,display,pointer-events;transition-duration:var(--missing,var(--dur));transition-timing-function:var(--ease,ease-out);transition-delay:6s}'
cases = [
    ('legacy_boundary', head + red * 254 + green, None),
    ('first_extra_rule', head + red * 255 + green, None),
    ('full_managed_boundary', head + red * 510 + green, None),
    ('over_managed_boundary', head + red * 510 + green + red, 'RuleLimit'),
    ('unproven_transition', head + red * 254 + green + transition, 'UncertifiedStylesheet'),
]

@contextmanager
def local(routes):
    seen = []
    class Supply(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            seen.append(self.path)
            if self.path not in routes:
                self.send_error(404)
                return
            content_type, content = routes[self.path]
            self.send_response(200)
            self.send_header('Content-Type', content_type)
            self.send_header('Content-Length', str(len(content)))
            self.send_header('Connection', 'close')
            self.end_headers()
            self.wfile.write(content)
    service = ThreadingHTTPServer(('127.0.0.1', 0), Supply)
    thread = threading.Thread(target=service.serve_forever, daemon=True)
    thread.start()
    try:
        yield service.server_port, seen
    finally:
        service.shutdown()
        service.server_close()
        thread.join(timeout=5)

def capture(exe, routes, held):
    with local(routes) as (port, seen), tempfile.TemporaryDirectory() as tmp:
        args = [str(exe), str(port), '--certify-static', '--fixed-first-frame',
                '--standards-body-flow', '--viewport', '96', '64',
                '--document-path', document, '--capture-origin', origin,
                '--capture-sheet', sheet]
        r = subprocess.run(args, capture_output=True, timeout=20, cwd=tmp)
        assert seen == [document, sheet], seen
        if held:
            assert r.returncode == 1 and not r.stdout and held in r.stderr.decode(), r
            return {'reason': held, 'stdout_bytes': 0, 'requests': seen}
        assert r.returncode == 0, r.stderr.decode()
        svg = Path(tmp, 'native.svg')
        svg.write_text(json.loads(r.stdout)['svg'])
        png = Path(tmp, 'native.png')
        subprocess.run(['/usr/bin/inkscape', str(svg), '--batch-process',
                       '--export-area-page', '--export-type=png',
                       f'--export-filename={png}'], check=True,
                       capture_output=True, timeout=20, cwd=tmp)
        return Image.open(png).convert('RGB').tobytes(), seen

results = []
with sync_playwright() as controlled:
    browser = controlled.chromium.launch(executable_path=str(chromium), chromium_sandbox=True,
        args=['--disable-background-networking', '--disable-sync', '--host-resolver-rules=MAP * ~NOTFOUND'])
    for name, css, hold in cases:
        routes = {document: ('text/html', html), sheet: ('text/css', css)}
        record = {'case': name, 'rules': css.count(b'}'), 'css_sha256': sha(css)}
        native = capture(renderer, routes, hold)
        if hold:
            record['native'] = native
        else:
            c = browser.new_context(viewport={'width':96, 'height':64}, device_scale_factor=1,
                                    java_script_enabled=False, offline=True, service_workers='block')
            seen = []
            def serve(route):
                path = route.request.url.removeprefix(origin)
                if path not in routes:
                    return route.abort()
                seen.append(path)
                content_type, content = routes[path]
                return route.fulfill(content_type=content_type, body=content)
            c.route('**/*', serve)
            page = c.new_page()
            page.goto(origin + document, wait_until='load')
            rgb = Image.open(BytesIO(page.screenshot(timeout=10000))).convert('RGB').tobytes()
            c.close()
            assert seen == [document, sheet] and native[0] == rgb, name
            assert rgb[0:3] == bytes((0,255,0)), name
            record['native'] = {'rgb_sha256': sha(native[0]), 'requests': native[1]}
            record['chromium'] = {'rgb_sha256': sha(rgb), 'requests': seen}
        results.append(record)
    browser.close()
print(json.dumps({'renderer_sha256': sha(renderer.read_bytes()), 'chromium_sha256': chromium_sha,
    'author_document_sha256': sha(html), 'viewport': [96,64], 'results': results}, indent=2))
