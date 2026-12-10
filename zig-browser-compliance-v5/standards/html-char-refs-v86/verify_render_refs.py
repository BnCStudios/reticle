"""Production HTTP entity integration, including Chromium screenshots and actions."""
from __future__ import annotations
from argparse import ArgumentParser
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from urllib.parse import urlsplit
import json
import re
import subprocess
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/"http-byte-input-v85"))
from run_loopback import CHROME, Reply, pixels, chromium_html
FONT="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"

def sha(data):return sha256(data).hexdigest()
def doc(body,css='',head='',encoding='utf-8'):
    html='<!doctype html><html><head>'+head+'<style>body{margin:0}.probe{display:block;width:160px;height:24px;padding:0;border:0;margin:0;background:red;color:transparent;font-family:"Noto Sans";font-weight:400;font-size:16px;line-height:24px}'+css+'</style></head><body>'+body+'</body></html>'
    return Reply(html.encode(encoding),(('Content-Type','text/html; charset='+encoding),))
def main():
    p=ArgumentParser()
    for n in ('chromium','baseline','native','audit','font','out'):p.add_argument('--'+n,type=Path,required=True)
    a=p.parse_args(); assert sha(a.chromium.read_bytes())==CHROME and sha(a.font.read_bytes())==FONT
    # Test CSS comparison while it is raw text, not a decoded attribute.
    # The two equivalent amp tokens have different parses in attribute/data.
    attr_css='.probe[data-x="&ampx"][data-y="&="]{background:lime}'
    cases={
        "amp-context":(doc('<div id=box class=probe data-x="&ampx" data-y="&amp;=">&ampx &amp=</div>', attr_css),"&x &=",[]),
        "markup-one-pass":(doc('<div id=box class=probe>&lt;b&gt;&#65 &amp;#x80;</div>','.probe{background:lime}'),"<b>A &#x80;",[]),
        "nonbreaking-space":(doc('<div id=box class=probe>A&nbsp;B&#xA0;C&#160;D</div>','.probe{background:lime}'),"A\xa0B\xa0C\xa0D",[]),
        "c1-and-transport":(doc('<div id=box class=probe data-wire="€" data-reference="&#x80;" data-once="&amp;#x80;">Bound</div>',
                            '.probe[data-wire="€"][data-reference="€"][data-once="&#x80;"]{background:lime}',encoding='windows-1252'),"Bound",[]),
        "replacement":(doc('<div id=box class=probe data-zero="&#0;" data-high="&#1114112;" data-surrogate="&#xD800;">Replacement</div>',
                             '.probe[data-zero="�"][data-high="�"][data-surrogate="�"]{background:lime}'),"Replacement",[]),
        "multiple-scalars":(doc('<div id=box class=probe data-ref="&NotEqualTilde;" data-expand="&nLt;">Pair</div>',
                                  '.probe[data-ref="≂̸"][data-expand="≪⃒"]{background:lime}'),"Pair",[]),
        "decode-linked-attrs":(doc('<div id=box class="pro&#98;e">Linked</div>',head='<link rel="style&#115;heet" href="&#47;entities.css">'),"Linked",['/entities.css']),
        "decoded-inline-declarations":(doc('<div id=box class=probe style="backgrou&#110;d:lime">Inline</div>'),"Inline",[]),
        "unknown-text":(doc('<div id=box class=probe>A &bogus; &#x; &#;</div>','.probe{background:lime}'),"A &bogus; &#x; &#;",[]),
    }
    styles=Reply(b'#box.probe{background:lime}',(('Content-Type','text/css; charset=utf-8'),))
    results=[];hits=[]
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            u=urlsplit(self.path); path=u.path; hits.append(path)
            if path=='/entities.css':reply=styles
            elif path.lstrip('/').removesuffix('.html') in cases:reply=cases[path.lstrip('/').removesuffix('.html')][0]
            else:return self.send_error(404)
            if u.query == 'observe':
                # Same pinned wire encoding. Inline, owned reference-only
                # observer reads the DOM; native gets the unchanged document.
                probe=b"""<pre id=result></pre><script>const x=document.getElementById('box'),r=x.getBoundingClientRect();document.getElementById('result').textContent=JSON.stringify([x.textContent,r.width,r.height,r.x,r.y]);</script>"""
                reply=Reply(reply.body+probe,reply.headers)
            self.send_response(200)
            for k,v in reply.headers:self.send_header(k,v)
            self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'self' 'unsafe-inline'; script-src "+("'unsafe-inline'" if u.query=="observe" else "'none'"))
            self.send_header('Content-Length',str(len(reply.body)));self.end_headers();self.wfile.write(reply.body)
        def log_message(self,*_):pass
    with ThreadingHTTPServer(('127.0.0.1',0),Server) as srv:
        t=Thread(target=srv.serve_forever,daemon=True);t.start()
        host=f'http://127.0.0.1:{srv.server_port}'
        try:
            for name,(reply,label,linked) in cases.items():
                path='/'+name+'.html'
                args=[str(srv.server_port),'--document-path',path,'--http-html-bytes','--certify-static','--standards-body-flow',
                         '--font-regular',str(a.font),'--viewport','160','96']
                old=subprocess.run([a.baseline,*args],capture_output=True,timeout=15)
                start=len(hits)
                current=subprocess.run([a.native,*args],capture_output=True,timeout=15)
                assert current.returncode==0,(name,current.stderr)
                frame=json.loads(current.stdout)
                assert hits[start:]==[path,*linked],(name,hits[start:])
                proof=subprocess.run([a.audit,*args],capture_output=True,timeout=15,check=True)
                assert current.stdout==proof.stdout,(name,"audit must not alter production output")
                expected=chromium_html(a.chromium,host+path+'?observe')
                ink=re.search(rb'native text proof for #box:([a-f0-9]*)',proof.stderr)
                geometry=re.search(rb'native layout proof for #box: (\d+)x(\d+) at (\d+),(\d+)',proof.stderr)
                assert ink and geometry,(name,proof.stderr)
                native=[bytes.fromhex(ink[1].decode()).decode(),*map(int, geometry.groups())]
                assert native==expected==[label,160,24,0,0],(name,native,expected)
                evidence=pixels(a.chromium,host+path,frame)
                assert evidence['exact'] and tuple(evidence['zig_samples'][0])==(0,255,0),(name,evidence)
                results.append({"id":name,"source_sha256":sha(reply.body),"text_and_rect":native,
                                "baseline_stderr_tail":old.stderr.decode().splitlines()[-1],"pixel":evidence,"linked":linked})
        finally:srv.shutdown();t.join()
    a.out.write_text(json.dumps({"cases":results,"native_sha256":sha(a.native.read_bytes()),"audit_sha256":sha(a.audit.read_bytes()),"chrome_sha256":CHROME,"font_sha256":FONT},
                        ensure_ascii=False,sort_keys=True,indent=2)+'\n')
    print(len(results),'exact production frame/text controls')
if __name__=="__main__":main()
