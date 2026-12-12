from collections import Counter
from pathlib import Path
from hashlib import sha256
from http.server import ThreadingHTTPServer,BaseHTTPRequestHandler
import argparse,json,re,subprocess,threading
import sys
p=Path(__file__).parent
args=argparse.ArgumentParser()
for name in ('baseline','candidate'):args.add_argument('--'+name,type=Path,required=True)
args.add_argument('--cyrl-charset-baseline',type=Path,help='Optional charset-only baseline, no isolated glyph path. Run one additional fixed, pinned-face outcome control against the candidate.')
opt=args.parse_args()
base=opt.baseline.resolve()
candidate=opt.candidate.resolve()
font=Path('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
prefix=b'<!doctype html><html><head>'
meta=b'<meta charset=windows-1251>'
post=b'</head><body><p>Plain text</p></body></html>'
closed=b'<!doctype html><html><head></head>'
body=b'<body><p>Plain text</p></body></html>'
r={
 '/late-meta': (prefix+b' '*1100+meta+post,'text/html',None),
 '/late-meta-visible-legacy-scalar': (prefix+b' '*1100+meta+post.replace(b'Plain text',b'\xe6'),'text/html',None),
 '/http-wins-meta':(prefix+b' '*1100+meta+post,'text/html; charset=windows-1252',None),
 '/bom-wins-http':(b'\xef\xbb\xbf'+prefix+b' '*1100+meta+post,'text/html; charset=windows-1252',None),
 '/non-html':(prefix+meta+post,'text/plain',None),
 '/xml-is-not-html':(prefix+meta+post,'application/xhtml+xml',None),
 '/compressed-denied':(prefix+meta+post,'text/html','gzip'),
 '/declared-raw-cap':(b'x'*(1048576+1),'text/html',None),
 '/post-head-meta-too-late':(closed+b' '*(1024-len(closed))+meta+body,'text/html',None),
 '/wrong-label-content-no-pragma':(prefix+b'<meta content="text/html; charset=windows-1251">'+post,'text/html',None),
}
seen=Counter()
class Handle(BaseHTTPRequestHandler):
 def do_GET(self):
    seen[self.path]+=1
    data,mime,coding=r[self.path]
    self.send_response(200);self.send_header('Content-Type',mime);self.send_header('Content-Length',str(len(data)))
    if coding is not None:self.send_header('Content-Encoding',coding)
    self.end_headers()
    try:self.wfile.write(data)
    except (BrokenPipeError,ConnectionResetError):pass
 def log_message(self,*args):pass
server=ThreadingHTTPServer(('127.0.0.1',0),Handle)
threading.Thread(target=server.serve_forever,daemon=True).start()
out={}
for x,(raw,mime,coding) in r.items():
 out[x]={}
 for who,exe in (('base',base),('candidate',candidate)):
    res=subprocess.run([str(exe),str(server.server_port),'--document-path',x,'--http-html-bytes','--certify-static','--standards-body-flow','--font-regular',str(font),'--viewport','128','64'],capture_output=True,timeout=5)
    err=res.stderr.decode()
    m=re.search(r'HTML byte input: (\S+) via (\S+)',err)
    if res.returncode: assert res.stdout==b''
    data={'charset':m[1] if m else None,'provenance':m[2] if m else None,'returned_frame':res.returncode==0,'frame_sha256':sha256(res.stdout).hexdigest(),'error':err.strip().splitlines()[-1] if res.returncode else None}
    if x=='/late-meta-visible-legacy-scalar':
      assert data['charset']==('windows-1252' if who=='base' else 'windows-1251')
      # This original control has no explicit face and isn't fixed. It
      # remains outside the isolated shape proof, even in the newer binary.
      if who=='candidate':
        assert not data['returned_frame'] and data['error'].endswith('UnsupportedText')
    out[x][who]=data
 assert seen[x]==2
 if x in ('/late-meta','/late-meta-visible-legacy-scalar'):
    assert out[x]['base']['charset']=='windows-1252' and out[x]['candidate']['charset']=='windows-1251'
 else:
    assert out[x]['base']==out[x]['candidate'],(x,out[x])
server.shutdown();server.server_close()
if opt.cyrl_charset_baseline is not None:
    # Don't replace the original standard/authority case: independently
    # compare both products on the same authenticated pinned author scope.
    cyrl_gate=p.parent/'native-html-isolated-cyrillic'/'cyrillic_native_gate.py'
    checked=subprocess.run([sys.executable,str(cyrl_gate),'--baseline',
       str(opt.cyrl_charset_baseline.resolve()),'--candidate',str(candidate),
       '--route','/late-real-zhe'],capture_output=True,check=True,timeout=15)
    out['/late-real-zhe-pinned-fixed']={
       'kind':'one deliberate outcome change, accurate UTF-8 glyph from the same Windows-1251 source',
       'receipt':json.loads(checked.stdout)['/late-real-zhe'],
    }
print(json.dumps(out,indent=2))
