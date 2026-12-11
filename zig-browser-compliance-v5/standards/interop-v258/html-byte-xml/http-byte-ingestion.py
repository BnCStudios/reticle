#!/usr/bin/env python3
"""Legacy XML-shaped encoding hints in actual bounded text/html input."""
from argparse import ArgumentParser
from pathlib import Path
from hashlib import sha256
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from threading import Thread
import json,subprocess
from playwright.sync_api import sync_playwright

p=ArgumentParser(description=__doc__)
p.add_argument('renderer',type=Path)
p.add_argument('chromium',type=Path)
p.add_argument('receipt',type=Path)
a=p.parse_args()
def digest(b):return sha256(b).hexdigest()
assert digest(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
URL='https://encoding-control.invalid/byte'
decl="<?xml version='1.0' encoding='windows-1251'?>"
body='<!doctype html><html><head>{}</head><body><button id=sample>Go</button></body></html>'
def case(name,mime,reference,enc,method,wire_codec,mark=b''):
    return name,mime,mark+reference.encode(wire_codec),len(reference.encode()),enc,method
rows_in=[
 case('single-byte-hint','text/html',decl+body.format(''),'windows-1251','xml_prescan','ascii'),
 case('meta-over-hint','text/html',decl+body.format('<meta charset=utf-8>'),'utf-8','meta_prescan','ascii'),
 case('transport-over-hint','text/html; charset=windows-1252',decl+body.format(''),'windows-1252','transport','ascii'),
 case('utf16le-signature','text/html',decl+body.format(''),'utf-16le','xml_prescan','utf-16le'),
 case('utf16be-signature','text/html',decl+body.format(''),'utf-16be','xml_prescan','utf-16be'),
 case('utf8-bom-over-hint','text/html',decl+body.format(''),'utf-8','bom','ascii',b'\xef\xbb\xbf'),
]
rows=[]
with sync_playwright() as pw:
    br=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    ctx=br.new_context(offline=True,service_workers='block',java_script_enabled=False)
    for name,mime,wire,size,expected,method in rows_in:
        pg=ctx.new_page()
        def route(r):
            if r.request.url!=URL:r.abort();return
            r.fulfill(status=200,headers={'Content-Type':mime,"Content-Security-Policy":"default-src 'none'"},body=wire)
        pg.route('**/*',route)
        assert pg.goto(URL,wait_until='load').ok
        ref=pg.evaluate('document.characterSet').lower()
        assert ref==expected and pg.locator('#sample').text_content()=='Go',(name,ref,expected)
        pg.close()
        seen=[]
        class Local(BaseHTTPRequestHandler):
            def log_message(self,*_): pass
            def do_GET(self):
                seen.append(self.path)
                if self.path!='/byte':self.send_error(404);return
                self.send_response(200)
                self.send_header('Content-Type',mime);self.send_header('Content-Length',str(len(wire)))
                self.end_headers();self.wfile.write(wire)
        with ThreadingHTTPServer(('127.0.0.1',0),Local) as server:
            t=Thread(target=server.serve_forever,kwargs={'poll_interval':.05},daemon=True);t.start()
            try:
                q=subprocess.run([str(a.renderer.resolve()),str(server.server_port),'--document-path','/byte',
                    '--http-html-bytes','--certify-static'],capture_output=True,timeout=10)
            finally:
                server.shutdown();t.join()
        observed=q.stderr.decode()
        assert seen==['/byte'] and q.returncode==0 and f'HTML byte input: {expected} via {method}; {len(wire)} response bytes, {size} UTF-8 bytes' in observed,(name,seen,q.returncode,observed)
        assert [e['name'] for e in json.loads(q.stdout)['actions']]==['Go'],name
        rows.append(dict(case=name,wire_sha256=digest(wire),encoding=ref,provenance=method,requests=seen,utf8_bytes=size,native_bytes=len(q.stdout)))
    br.close()
a.receipt.write_text(json.dumps(dict(scope='six ordinary text/html HTTP charset controls; no XML document parsing',renderer_sha256=digest(a.renderer.read_bytes()),cases=rows),indent=2)+'\n')
print('Six Chromium/Zig HTTP XML-shaped byte-hint controls matched')
