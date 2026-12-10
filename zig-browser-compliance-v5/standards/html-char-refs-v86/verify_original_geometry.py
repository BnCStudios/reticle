"""Exact HTTP input replays in the production snapshot executable, not the HTML oracle."""
from __future__ import annotations
import argparse
import base64
from collections import defaultdict
from dataclasses import dataclass
import gzip
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import urlsplit
from PIL import Image
V84_SUPPORT=Path(__file__).resolve().parent.parent/'goal-html84'
if V84_SUPPORT.is_dir():
    sys.path.insert(0,str(V84_SUPPORT))

from verify_wpt import CHROME, REV, sha, original, Proof
from html_byte_stream import SCOPE, HARNESS

VIEW=(160,96)
BOM={'utf-8-sig':b'\xef\xbb\xbf','utf-16le':b'\xff\xfe','utf-16be':b'\xfe\xff'}

@dataclass(frozen=True)
class Reply:
    body: bytes
    headers: tuple
    code: int=200

def authored(token, encoding, content_type, meta='', prefix=b'', tail=b'', href='/authored/fixture.css', sri=''):
    doc=('<!doctype html>'+meta+
         '<link rel=stylesheet href="'+href+'"'+(' integrity="'+sri+'"' if sri else '')+'>'
         '<script src="/never-external.js"></script>'
         '<style>body{margin:0}.probe{width:80px;height:20px;background:red}.'+token+'{background:lime}</style>'
         '<div class="probe '+token+'"></div>')
    body=prefix+doc.encode(encoding)+tail
    return Reply(body,(('Content-Type',content_type),))

def snapshot(run,port,path,optin=True,geometry=VIEW):
    cmd=[run,str(port),'--document-path',path,'--certify-static','--standards-body-flow','--viewport',*map(str,geometry)]
    if optin:cmd+=['--http-html-bytes']
    if geometry==(640,400):cmd+=['--font-regular',str(FONT_FILE)]
    r=subprocess.run(cmd,capture_output=True,timeout=15)
    diag=r.stderr.decode()
    frame=json.loads(r.stdout) if r.returncode==0 else None
    return region(r,diag,frame)

def region(r,diag,frame):
    parse=re.search(r'HTML byte input: ([a-z0-9-]+) via ([a-z_]+); (\d+) response bytes, (\d+) UTF-8 bytes',diag)
    return {'exit_code':r.returncode,'stdout_sha256':sha(r.stdout),'stdout_length':len(r.stdout),'stderr':diag,'frame':frame,
            'receipt':{'encoding':parse[1],'source':parse[2],'wire_bytes':int(parse[3]),'decoded_bytes':int(parse[4])}if parse else None}

def chrome(c,td,*args):
    return subprocess.run([c,'--headless','--disable-background-networking','--no-first-run','--disable-sync',
        '--no-proxy-server','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1',
        '--user-data-dir='+str(td/'profile'),*args],capture_output=True,check=True,timeout=20)

def chromium_html(c,url):
    with TemporaryDirectory(prefix='v85-html-orig-') as d:
        ref=chrome(c,Path(d),'--dump-dom',url)
    data=Proof();data.feed(ref.stdout.decode())
    return json.loads(data.text)

def pixels(c,url,frame):
    with TemporaryDirectory(prefix='v85-html-pixels-') as d:
        d=Path(d); svg=d/'native.svg'; svg.write_text(frame['svg'])
        rows={}
        for name,source in [('chromium',url),('zig',svg.as_uri())]:
            dst=d/(name+'.png')
            # The reference PNG views the original HTTP page; only the Zig PNG
            # rasterizes the actual production renderer's SVG.
            chrome(c,d,'--hide-scrollbars','--force-device-scale-factor=1','--window-size='+','.join(map(str,VIEW)),
                   '--screenshot='+str(dst),source)
            with Image.open(dst) as image:
                rgb=image.convert('RGB')
                assert rgb.size==VIEW
                rows[name]=(rgb.tobytes(),rgb.getpixel((10,10)),rgb.getpixel((110,10)))
        return {'exact':rows['chromium'][0]==rows['zig'][0],
                'chromium_rgb_sha256':sha(rows['chromium'][0]),'zig_rgb_sha256':sha(rows['zig'][0]),
                'chromium_samples':rows['chromium'][1:],'zig_samples':rows['zig'][1:]}

def main():
    p=argparse.ArgumentParser()
    for n in ('wpt','chromium','baseline','native','audit','font','out'):p.add_argument('--'+n,type=Path,required=True)
    a=p.parse_args(); global FONT_FILE
    FONT_FILE=a.font
    assert sha(a.font.read_bytes())=='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
    here=Path(__file__).resolve().parent
    assert sha(a.chromium.read_bytes())==CHROME
    pins=json.loads(((V84_SUPPORT if V84_SUPPORT.is_dir() else here)/'wpt-blobs.json').read_text())
    sources={}
    orig_names=sorted(k for k in pins if k.startswith(SCOPE+'the-input-byte-stream-') and k.endswith('.html'))
    assert len(orig_names)==11
    for k in orig_names:
        raw=original(a.wpt,k,pins)
        c=original(a.wpt,k+'.headers',pins).decode().strip().split(': ',1)[1] if k+'.headers' in pins else 'text/html'
        text=raw.decode('utf-16' if raw.startswith((b'\xff\xfe',b'\xfe\xff')) else 'utf-8-sig')
        assert len(re.findall(r'(?is)<script(?:\s[^>]*)?>(.*?)</script>',text))==3
        assert "assert_equals(document.getElementById('box').offsetWidth, 100)" in text
        sources['/'+k]=Reply(raw,(('Content-Type',c),))
    for k in pins:
        if k.startswith(SCOPE+'support/') and k.endswith('.css'):
            sources['/'+k]=Reply(original(a.wpt,k,pins),(('Content-Type','text/css'),))
    scenarios={
      'header-conflict':(authored('café','iso-8859-1','text/html; foo="ignored; charset=utf-8"; Charset="iso-8859-1"','<meta charset=utf-8>'),'windows-1252','transport'),
      'utf8-bom':(authored('café','utf-8','text/html; charset=windows-1252',prefix=BOM['utf-8-sig']),'utf-8','bom'),
      'utf16le-bom':(authored('café','utf-16le','text/html; charset=windows-1252',prefix=BOM['utf-16le']),'utf-16le','bom'),
      'utf16be-bom':(authored('café','utf-16be','text/html; charset=windows-1252',prefix=BOM['utf-16be']),'utf-16be','bom'),
      'meta-iso885915':(authored('coat€','iso-8859-15','text/html','<meta content="text/html; charset=iso-8859-15" http-equiv=content-type>'),'iso-8859-15','meta_prescan'),
      'fallback':(authored('café','windows-1252','text/html'),'windows-1252','fallback'),
      'meta-after-unknown-label':(authored('coat€','iso-8859-15','text/html; charset=not-an-encoding','<meta charset=iso-8859-15>'),'iso-8859-15','meta_prescan'),
    }
    cssraw='@charset "utf-8";\n.probe{margin:0}'.encode()
    sri=lambda val:'sha256-'+base64.b64encode(sha256(val).digest()).decode()
    scenarios['utf8-linked-sri']=(authored('café','windows-1252','text/html; charset=windows-1252',
         href='/authored/preamble.css',sri=sri(cssraw)),'windows-1252','transport')
    for key,(response,*_) in scenarios.items():sources['/authored/'+key+'.html']=response
    sources['/authored/preamble.css']=Reply(cssraw,(('Content-Type','text/css'),))
    sources['/authored/other-charset.css']=Reply(b'@charset "iso-8859-15";.probe{margin:0}',(('Content-Type','text/css'),))
    sources['/authored/misplaced-charset.css']=Reply(b' @charset "utf-8";.probe{margin:0}',(('Content-Type','text/css'),))
    sources['/authored/no-proof.css']=Reply('.café{margin:0}'.encode(),(('Content-Type','text/css'),))

    sources['/authored/fixture.css']=Reply(b'.probe{margin:0}',(('Content-Type','text/css'),))
    meta_cases={
      'duplicate-mime':(Reply(b'<!doctype html>',(('Content-Type','text/html'),('Content-Type','text/html'))),'AmbiguousDocumentMediaType'),
      'ambiguous-charset':(Reply(b'<!doctype html>',(('Content-Type','text/html; charset=utf-8; CHARSET=windows-1252'),)),'AmbiguousDocumentCharset'),
      'wrong-mime':(Reply(b'<!doctype html>',(('Content-Type','text/plain'),)),'NotHtml'),
      'gzip-encoding':(Reply(gzip.compress(b'<!doctype html>'),(('Content-Type','text/html'),('Content-Encoding','gzip'))),'ContentEncodingNotAllowed'),
      'duplicate-encoding':(Reply(b'<!doctype html>',(('Content-Type','text/html'),('Content-Encoding','identity'),('Content-Encoding','identity'))),'ContentEncodingNotAllowed'),
      'bad-param':(Reply(b'<!doctype html>',(('Content-Type','text/html; charset="unfinished'),)),'InvalidDocumentMediaType'),
      'unsupported-decode':(authored('café','utf-8','text/html; charset=shift_jis'),'UnsupportedEncoding'),
      'redirect':(Reply(b'',(('Content-Type','text/html'),('Location','/never-external.js')),302),'RedirectNotAllowed'),
      'too-large':(Reply(b'x'*(1024*1024+1),(('Content-Type','text/html; charset=utf-8'),)),'InputLimit'),
      'sri-raw-prefix-required':(authored('café','windows-1252','text/html; charset=windows-1252',
         href='/authored/preamble.css',sri=sri(b'\n.probe{margin:0}')),'StylesheetIntegrityMismatch'),
      'css-other-declared-encoding':(authored('café','windows-1252','text/html; charset=windows-1252',
         href='/authored/other-charset.css'),'UnsupportedStylesheetEncoding'),
      'css-misplaced-charset':(authored('café','windows-1252','text/html; charset=windows-1252',
         href='/authored/misplaced-charset.css'),'UnsupportedAtRule'),
      'css-no-proof-bytes':(authored('café','windows-1252','text/html; charset=windows-1252',
         href='/authored/no-proof.css'),'UnsupportedStylesheetEncoding'),
      'expands-too-large':(Reply(b'\x80'*(400*1024),(('Content-Type','text/html; charset=windows-1252'),)),'DecodedInputTooLarge'),
    }
    for key,(response,_) in meta_cases.items():sources['/controls/'+key+'.html']=response
    sources['/resources/testharness.js']=Reply(HARNESS,(('Content-Type','application/javascript; charset=utf-8'),))
    sources['/resources/testharnessreport.js']=Reply(b'',(('Content-Type','application/javascript; charset=utf-8'),))
    hits=[]
    class Server(BaseHTTPRequestHandler):
        def do_GET(self):
            path=urlsplit(self.path).path
            reply=sources.get(path)
            hits.append({'path':path,'accept':self.headers.get('Accept'),'body_sha256':sha(reply.body) if reply else None})
            if not reply:return self.send_error(404)
            self.send_response(reply.code)
            for k,v in reply.headers:self.send_header(k,v)
            # Allow reference original WPT scripts only; the authored viewport
            # probes have an owned sentinel but prohibit script execution.
            csp="default-src 'none'; style-src 'self' 'unsafe-inline'; script-src "
            self.send_header('Content-Security-Policy',csp+("'self' 'unsafe-inline'" if path.startswith('/'+SCOPE) else "'none'"))
            self.send_header('Content-Length',str(len(reply.body)))
            self.end_headers()
            try:self.wfile.write(reply.body)
            except (BrokenPipeError, ConnectionResetError):pass
        def log_message(self,*args):pass
    found=defaultdict(list)
    with ThreadingHTTPServer(('127.0.0.1',0),Server) as srv:
        t=Thread(target=srv.serve_forever,daemon=True);t.start()
        host=f'http://127.0.0.1:{srv.server_port}'
        try:
            for key,(resp,encoding,source) in scenarios.items():
                path='/authored/'+key+'.html'
                start=len(hits); older=snapshot(a.baseline,srv.server_port,path,False)
                older_hits=hits[start:]; start=len(hits)
                legacy=snapshot(a.native,srv.server_port,path,False)
                legacy_hits=hits[start:]; start=len(hits)
                now=snapshot(a.native,srv.server_port,path)
                now_hits=hits[start:]
                assert older==legacy and older_hits==legacy_hits,(key,older,legacy)
                assert now['frame'] and now['receipt']['encoding']==encoding and now['receipt']['source']==source, (key,now)
                assert now['receipt']['wire_bytes']==len(resp.body)
                css_path='/authored/preamble.css' if key=='utf8-linked-sri' else '/authored/fixture.css'
                assert [h['path'] for h in now_hits]==[path,css_path]
                assert now_hits[1]['body_sha256']==sha(sources[css_path].body)
                assert now_hits[0]['body_sha256']==sha(resp.body)
                offset = len(next(mark for mark in BOM.values() if resp.body.startswith(mark))) if source=='bom' else 0
                decoded = resp.body[offset:].decode(encoding).encode('utf-8')
                assert now['receipt']['decoded_bytes']==len(decoded)
                frame=now.pop('frame')
                assert frame['certificate']['document_sha256']==sha(decoded)
                now['rendered_document_sha256']=frame['certificate']['document_sha256']
                visual=pixels(a.chromium,host+path,frame)
                assert visual['exact'] and tuple(visual['zig_samples'][0])==(0,255,0),(key,visual)
                legacy.pop('frame')
                found['authored'].append({'id':key,'response_sha256':sha(resp.body),'response_media_type':dict(resp.headers)['Content-Type'],
                    'zig':now,'legacy':legacy,'receipt_and_shapes':visual,'native_requests':now_hits})
            for k in orig_names:
                path='/'+k; start=len(hits)
                now=snapshot(a.native,srv.server_port,path,True,(640,400)); nav=hits[start:]; start=len(hits)
                assert now['frame'], (path,now)
                audited=snapshot(a.audit,srv.server_port,path,True,(640,400))
                assert now['stdout_sha256']==audited['stdout_sha256'] and now['frame']==audited['frame']
                width=re.search(r'native layout proof for #box: (\d+)x(\d+) at (\d+),(\d+)',audited['stderr'])
                assert width and int(width[1])==100, (path,audited['stderr'])
                assert 'native text proof for #box:c2a0' in audited['stderr']
                assert nav==hits[start:],(path,nav,hits[start:])
                start=len(hits)
                before=snapshot(a.baseline,srv.server_port,path,False,(640,400))
                baseline_hits=hits[start:]; start=len(hits)
                no_flag=snapshot(a.native,srv.server_port,path,False,(640,400))
                no_flag_hits=hits[start:]
                assert before==no_flag and baseline_hits==no_flag_hits,(k,before,no_flag)
                assert not any('/resources/testharness' in h['path'] for h in nav)
                ref=chromium_html(a.chromium,host+path)
                assert ref['checks'] and all(row[1] for row in ref['checks'])
                assert now['receipt']['encoding']==ref['encoding'],(k,now,ref)
                assert nav[0]['body_sha256']==sha(sources[path].body)
                found['original'].append({'id':k,'source_sha256':sha(sources[path].body),
                    'receipt_match':True,'chromium':ref,'native_requests':nav,'native_offset_width':int(width[1]),
                    'native_frame':now['frame'] is not None,'native':{k:v for k,v in now.items() if k!='frame'},
                    'legacy':{k:v for k,v in no_flag.items() if k!='frame'}})
            for key,(_,error) in meta_cases.items():
                path='/controls/'+key+'.html'; start=len(hits)
                now=snapshot(a.native,srv.server_port,path); nav=hits[start:]
                assert now['exit_code']!=0 and not now['stdout_length'] and error in now['stderr'],(key,now)
                assert len(nav)==(2 if 'css-' in key or 'sri-' in key else 1) and nav[0]['path']==path,(key,nav)
                assert not any(x['path']=='/never-external.js' for x in nav)
                found['refusals'].append({'id':key,'error':error,'native_requests':nav})
            for args in [['snapshot','--http-html-bytes','--certify-static'],
                         [str(srv.server_port),'--http-html-bytes'],
                         [str(srv.server_port),'--http-html-bytes','--scripted'],
                         [str(srv.server_port),'--http-html-bytes','--stable'],
                         [str(srv.server_port),'--http-html-bytes','--local-journey']]:
                start=len(hits)
                r=subprocess.run([a.native,*args],input=b'',capture_output=True,timeout=10)
                assert r.returncode!=0 and not r.stdout and len(hits)==start
                found['refusals'].append({'id':' '.join(args[1:]),'rejected_before_connection':True})
        finally:
            srv.shutdown();t.join()
    report={'revision':REV,'chromium_sha256':CHROME,'baseline_sha256':sha(a.baseline.read_bytes()),
            'native_sha256':sha(a.native.read_bytes()),'audit_sha256':sha(a.audit.read_bytes()),'legacy_captures_equal':len(found['authored'])+len(found['original']),**found}
    a.out.write_text(json.dumps(report,sort_keys=True,ensure_ascii=False,indent=2)+'\n')
    print({'authored_frames_exact':sum(x['receipt_and_shapes']['exact'] for x in found['authored']),
           'original_http_decodes_matching':sum(x['receipt_match'] for x in found['original']),
           'original_native_frames':sum(x['native_frame'] for x in found['original']),
           'legacy_capsules_unchanged':report['legacy_captures_equal'],'negative_controls':len(found['refusals'])})
    print([(Path(x['id']).name,x['native']['stderr'].splitlines()[-1]) for x in found['original']])
if __name__=='__main__':main()
