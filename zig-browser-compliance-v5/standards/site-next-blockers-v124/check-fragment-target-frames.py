import argparse
import hashlib
import http.server
import io
import json
from pathlib import Path
import subprocess
import threading
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

p = argparse.ArgumentParser()
p.add_argument('--chromium', type=Path, required=True)
p.add_argument('--native', type=Path, required=True)
a = p.parse_args()
assert hashlib.sha256(a.chromium.read_bytes()).hexdigest() == 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
before = '''<!doctype html><html><head><style>html,body{margin:0}.tile{width:30px;height:20px;background:red}
.tile:target{background:blue}.tile:not(:target){background:lime}</style>'''
after = '''</head><body><a style="display:none" href="#anchor">Go</a><div id="anchor" class="tile"></div></body></html>'''
source = before + after
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ('/safe', '/meta', '/refresh', '/legacy'):
            self.send_error(404)
            return
        html = (before + '<meta HTTP-EQUIV="Refresh" content="0;url=#anchor">' + after) if self.path == '/meta' else source
        payload = html.encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; no-equals' if self.path == '/legacy' else 'text/html')
        self.send_header('Content-Length', str(len(payload)))
        if self.path == '/refresh':
            self.send_header('rEfReSh', '0; url=#anchor')
        self.end_headers()
        self.wfile.write(payload)
    def log_message(self, *args):
        pass
with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler) as server:
    t = threading.Thread(target=server.serve_forever, daemon=True)
    t.start()
    port = server.server_port
    url = f'http://127.0.0.1:{port}/safe'
    args = ['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','80','80']
    def run(path, flags=args):
        return subprocess.run([a.native.resolve(), str(port), '--document-path', path, *flags], capture_output=True, timeout=10)
    try:
        static = run('/safe')
        assert static.returncode == 0, static.stderr
        raw_metadata = run('/legacy')
        assert raw_metadata.returncode == 0 and raw_metadata.stdout == static.stdout, raw_metadata.stderr
        with sync_playwright() as play:
            browser = play.chromium.launch(executable_path=str(a.chromium.resolve()), chromium_sandbox=True,
                                           args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND,EXCLUDE 127.0.0.1'])
            c = browser.new_context(java_script_enabled=False, viewport={'width':80,'height':80}, device_scale_factor=1)
            page = c.new_page()
            eval_ = """()=>{const n=document.querySelector('.tile');
                          return [n.matches(':target'), n.matches(':not(:target)'),getComputedStyle(n).backgroundColor]}"""
            page.goto(url)
            initial = page.evaluate(eval_)
            assert initial == [False, True, 'rgb(0, 255, 0)'], initial
            ref = Image.open(io.BytesIO(page.screenshot())).convert('RGB')
            page.goto(url+'#anchor', wait_until='commit')
            navigated = page.evaluate(eval_)
            assert navigated == [True, False, 'rgb(0, 0, 255)'], navigated
            page.set_content('<!doctype html><html><head><style>body{margin:0}svg{display:block}</style>'+json.loads(static.stdout)['svg'])
            actual = Image.open(io.BytesIO(page.screenshot())).convert('RGB')
            assert ImageChops.difference(ref, actual).getbbox() is None
            browser.close()
        refusers = [('/meta', args, 'UnsupportedSelector'), ('/refresh', args, 'UnsupportedSelector'),
                    ('/safe#anchor', args, 'InvalidDocumentPath'),
                    ('/safe', [x for x in args if x != '--fixed-first-frame'], 'UnsupportedSelector')]
        refusals = []
        for path, flags, marker in refusers:
            outcome = run(path, flags)
            diagnostics = outcome.stderr.decode().strip()
            assert outcome.returncode != 0 and not outcome.stdout and marker in diagnostics, (path, diagnostics, outcome.stdout[:120])
            refusals.append(dict(path=path, exit=outcome.returncode, bytes_out=0, diagnostics=diagnostics))
    finally:
        server.shutdown()
print(json.dumps(dict(initial=initial, after_fragment_navigation_in_chromium=navigated, pixel_differences=0,
                     legacy_no_charset_decode='byte-identical', native_refusals=refusals), indent=2))
