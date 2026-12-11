#!/usr/bin/env python3
"""Authored loopback controls only, no ordinary browser execution or network script APIs."""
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
CSS_PATH = '/fixture/style.css'
CSS = b'#status{color:#137a5b}'
BEFORE = b'<p id=status>Ready</p><button id=go>Go</button><script data-on-click=go>dom.setText("status","Saved");dom.setText("go","Saved");</script>'
WITH_LINK = b'<link rel=stylesheet href=style.css>' + BEFORE
REJECT = b'<p id=status>Ready</p><button id=go>Go</button><script data-on-click=go>dom.setText("status","Never");dom.setText("missing","No");</script>'
WITH_REJECT = b'<link rel=stylesheet href=style.css>' + REJECT

@contextmanager
def server(html):
    seen = []
    routes = {DOC: ('text/html', html), CSS_PATH: ('text/css', CSS)}
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            mime, data = routes.get(self.path, ('text/plain', b''))
            status = 200 if self.path in routes else 404
            seen.append([self.path, status])
            self.send_response(status)
            self.send_header('Content-Type', mime)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
    with ThreadingHTTPServer(('127.0.0.1', 0), Handler) as srv:
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()
        try:
            yield str(srv.server_port), seen
        finally:
            srv.shutdown()
            t.join()

def run(exe, html, argv):
    with server(html) as (port, seen):
        q = subprocess.run([str(exe), port, '--document-path', DOC, *argv],
                           stdin=subprocess.DEVNULL, capture_output=True, timeout=15)
    d = json.loads(q.stdout) if q.stdout and q.returncode == 0 else None
    fills = {}
    if d is not None:
        for n in ET.fromstring(d['svg']).iter('{http://www.w3.org/2000/svg}text'):
            fills[''.join(n.itertext())] = n.get('fill')
    return dict(exit=q.returncode, stdout_bytes=len(q.stdout), stderr=q.stderr.decode(),
                wire=seen, generation=(d or {}).get('generation'), fills=fills,
                linked_green=((d or {}).get('svg') or '').count('#137a5b'),
                action_names=[a.get('name') for a in (d or {}).get('actions', [])])

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--renderer', type=Path, required=True)
    p.add_argument('--out', type=Path, required=True)
    p.add_argument('--candidate-args-json', help='Optional JSON array with approved candidate CLI mode arguments')
    a = p.parse_args()
    exe = a.renderer.resolve(strict=True)
    doc_wire = [[DOC, 200]]
    linked_wire = doc_wire + [[CSS_PATH, 200]]
    controls = {}
    controls['legacy_linked_script_refuses'] = run(exe, WITH_LINK, ['--scripted'])
    c = controls['legacy_linked_script_refuses']
    assert c['exit'] == 1 and c['stdout_bytes'] == 0 and c['wire'] == doc_wire and 'UnsupportedExternalStylesheet' in c['stderr']
    controls['linked_stylesheet_alone'] = run(exe, WITH_LINK, ['--stable'])
    c = controls['linked_stylesheet_alone']
    assert c['exit'] == 0 and c['wire'] == linked_wire and c['linked_green'] > 0, c
    controls['old_script_action_alone'] = run(exe, BEFORE, ['--scripted','--activate','1','go'])
    c = controls['old_script_action_alone']
    assert c['exit'] == 0 and c['wire'] == doc_wire and c['generation'] == 2 and 'Saved' in c['action_names'], c
    if a.candidate_args_json:
        args = json.loads(a.candidate_args_json)
        assert type(args) is list and all(type(x) is str for x in args)
        def bound(source):
            fields = {'{document_sha256}': sha256(source).hexdigest(),
                      '{css_sha256}': sha256(CSS).hexdigest(),
                      '{css_route}': CSS_PATH,
                      '{css_href}': 'style.css'}
            return [fields.get(x, x) for x in args]
        controls['candidate_first'] = run(exe, WITH_LINK, bound(WITH_LINK))
        c = controls['candidate_first']
        assert c['exit'] == 0 and c['wire'] == linked_wire and c['generation'] == 1 and c['linked_green'] > 0, c
        controls['candidate_action_reuses_sealed_css'] = run(exe, WITH_LINK, [*bound(WITH_LINK),'--activate','1','go'])
        c = controls['candidate_action_reuses_sealed_css']
        assert c['exit'] == 0 and c['wire'] == linked_wire and c['generation'] == 2 and c['linked_green'] > 0 and 'Saved' in c['action_names'], c
        controls['candidate_invalid_action_no_publication'] = run(exe, WITH_REJECT, [*bound(WITH_REJECT),'--activate','1','go'])
        c = controls['candidate_invalid_action_no_publication']
        assert c['exit'] == 1 and c['wire'] == linked_wire and not c['stdout_bytes'], c
        def reject_case(name, html, argv, routes, error):
            c=run(exe, html, argv); controls[name]=c
            assert c['exit'] != 0 and not c['stdout_bytes'] and c['wire']==routes and error in c['stderr'],c
        wrong_document=bound(WITH_LINK)
        wrong_document[2]='0'*64
        reject_case('wrong_document_digest_before_css',WITH_LINK,wrong_document,doc_wire,'StylesheetIntegrityMismatch')
        wrong_css=bound(WITH_LINK)
        wrong_css[4]='0'*64
        reject_case('wrong_css_digest',WITH_LINK,wrong_css,linked_wire,'StylesheetIntegrityMismatch')
        module=WITH_LINK+b'<script type=module src=never.js></script>'
        reject_case('startup_module_not_run',module,bound(module),linked_wire,'UnboundScriptedStartup')
        cross=bound(WITH_LINK)
        cross[3]='https://other.invalid/style.css'
        reject_case('foreign_route_never_fetched',WITH_LINK,cross,[],'StylesheetOriginMismatch')
    a.out.write_text(json.dumps({'scope':'Authored loopback diagnostic fixture; no Three.js original/frame parity or Web API admission.',
                                 'renderer_sha256':sha256(exe.read_bytes()).hexdigest(),
                                 'fixture':{'css_path':CSS_PATH,'css_sha256':sha256(CSS).hexdigest(),
                                            'linked_html_sha256':sha256(WITH_LINK).hexdigest(),
                                            'linked_rejected_html_sha256':sha256(WITH_REJECT).hexdigest()},
                                 'controls':controls}, indent=2)+'\n')
if __name__ == '__main__':
    main()
