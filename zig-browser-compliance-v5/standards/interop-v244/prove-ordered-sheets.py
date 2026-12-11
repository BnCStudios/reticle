#!/usr/bin/env python3
"""Exercise the digest-pinned scripted browser over a local HTTP archive."""
import argparse
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import threading
import xml.etree.ElementTree as ET

DOC = '/fixture/index.html'
ORIGIN = 'https://replay.invalid'
SHEETS = dict([
    ('base.css', b'#status {color:#882211}'),
    ('patch.css', b'#status {color:#137a5b}'),
    ('button.css', b'#go {color:#422afa}'),
    ('body.css', b'#go {color:#6a35b2}'),
])
HREFS = list(SHEETS)
ACTION = ['--activate', '1', 'go']
SCRIPT = b'<p id=status>Ready</p><button id=go>Go</button><script data-on-click=go>dom.setText("status","Saved");dom.setText("go","Saved");</script>'

def digest(data):
    return sha256(data).hexdigest()

def page(names, suffix=b''):
    return b''.join(('<link rel=stylesheet href="'+n+'">').encode() for n in names) + SCRIPT + suffix

@contextmanager
def server(html, sheets, overrides):
    seen = []
    routes = {DOC: (200,'text/html',html,{})}
    routes.update(('/fixture/'+k, (200,'text/css',v,{})) for k,v in sheets.items())
    routes.update(overrides)
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            seen.append(self.path)
            status, mime, body, headers = routes.get(self.path, (404,'text/plain',b'',{}))
            self.send_response(status)
            self.send_header('Content-Type', mime)
            self.send_header('Content-Length', str(len(body)))
            for k,v in headers.items():
                self.send_header(k,v)
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as srv:
        worker = threading.Thread(target=srv.serve_forever, kwargs={'poll_interval':0.05}, daemon=True)
        worker.start()
        try:
            yield str(srv.server_port), seen
        finally:
            srv.shutdown()
            worker.join()

def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('renderer',type=Path)
    args.add_argument('out',type=Path)
    args = args.parse_args()
    exe = args.renderer.resolve(strict=True)
    controls = {}
    def run(name, html, names, *, actions=(), css=SHEETS, pins=None, overrides=None, doc_sha=None,
            error=None, wire=(), generation=1, colors=(), superseded=(), action_name="Go"):
        pairs = list(pins if pins is not None else [(n,digest(css[n])) for n in names])
        href, sha = pairs[0]
        flags = ['--captured-scripted', ORIGIN, doc_sha or digest(html), href, sha]
        for href, sha in pairs[1:]:
            flags += ['--stylesheet', href, sha]
        with server(html, css, overrides or {}) as (port, seen):
            q = subprocess.run([str(exe),port,'--document-path',DOC,*flags,*actions],
                               stdin=subprocess.DEVNULL,capture_output=True,timeout=15)
        receipt = dict(exit=q.returncode, wire=seen, diagnostic=q.stderr.decode(), stdout_bytes=len(q.stdout))
        assert seen == list(wire), (name, receipt)
        if error:
            assert q.returncode != 0 and not q.stdout and error in receipt['diagnostic'], (name,receipt)
        else:
            assert q.returncode == 0, (name,receipt)
            data = json.loads(q.stdout)
            marks = ET.fromstring(data['svg']).iter('{http://www.w3.org/2000/svg}use')
            receipt['generation'] = data['generation']
            receipt['glyph_colors'] = sorted({t.get('fill') for t in marks if t.get('fill')})
            receipt['action_names'] = [x['name'] for x in data['actions']]
            assert data['generation'] == generation and action_name in receipt['action_names'], (name, receipt)
            assert set(colors) <= set(receipt['glyph_colors']) and not set(superseded) & set(receipt['glyph_colors']), (name, receipt)
        controls[name] = receipt
    def wire(names):
        return [DOC,*('/fixture/'+n for n in names)]

    two = HREFS[:2]
    run('cascade_order',page(two),two,wire=wire(two),colors=['#137a5b'],superseded=['#882211'])
    run('reverse_document_and_pins',page(two[::-1]),two[::-1],wire=wire(two[::-1]),colors=['#882211'],superseded=['#137a5b'])
    run('four_sheets_once_two_actions',page(HREFS),HREFS,actions=[*ACTION,'--activate','2','go'],
        wire=wire(HREFS),generation=3,colors=['#137a5b','#6a35b2'],superseded=['#882211','#422afa'],action_name='Saved')
    fail = 'UnlistedCaptureStylesheet'
    run('incorrect_source_order',page(two),two[::-1],wire=wire(two[::-1]),error=fail)
    run('missing_source_pin',page(two),two[:1],wire=wire(two[:1]),error=fail)
    run('extra_pin',page(two[:1]),two,wire=wire(two),error=fail)
    run('duplicated_canonical_route',page(two),[],pins=[(two[0],digest(SHEETS[two[0]])),
        ('/fixture/'+two[0],digest(SHEETS[two[0]]))],error='InvalidCapturedScriptedArguments')
    run('too_many_pins',page(HREFS),HREFS+[HREFS[0]],error='InvalidCapturedScriptedArguments')
    run('sheet_after_action',page(two[:1]),two[:1],actions=[*ACTION,'--stylesheet',two[1],digest(SHEETS[two[1]])],
        error='InvalidCapturedScriptedArguments')
    run('wrong_document_before_sheet_io',page(two),two,doc_sha='0'*64,wire=[DOC],error='StylesheetIntegrityMismatch')
    run('wrong_sheet_before_further_sheet_io',page(two),[],pins=[(two[0],'0'*64),(two[1],digest(SHEETS[two[1]]))],
        wire=wire(two[:1]),error='StylesheetIntegrityMismatch')
    run('late_sheet_mime_refusal',page(two),two,overrides={'/fixture/'+two[1]:(200,'text/html',SHEETS[two[1]],{})},
        wire=wire(two),error='NotStylesheet')
    run('late_redirect_never_followed',page(two),two,
        overrides={'/fixture/'+two[1]:(302,'text/css',b'',{'Location':'/never.css'})},wire=wire(two),error='RedirectNotAllowed')
    run('foreign_second_never_fetched',page(two),[],pins=[(two[0],digest(SHEETS[two[0]])),
        ('https://other.invalid/p.css','0'*64)],error='StylesheetOriginMismatch')
    run('late_action_cannot_publish_first_action',page(two),two,actions=[*ACTION,'--activate','1','go'],
        wire=wire(two),error='StaleGeneration')
    oversized = {k:SHEETS[k]+b' '*(131100-len(SHEETS[k])) for k in two}
    run('aggregate_budget',page(two),two,css=oversized,wire=wire(two),error='StylesheetLimit')
    args.out.write_text(json.dumps(dict(profile='authored loopback only, no site or conformance credit',
        renderer_sha256=digest(exe.read_bytes()), controls=controls),indent=2)+'\n')
    print(f'{len(controls)} ordered stylesheet CLI controls passed')
if __name__ == '__main__':
    main()
