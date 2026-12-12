"""Independent, offline exact previously frozen Iterator landing fixture."""
import contextlib,hashlib,json,selectors,threading,xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
D=Path(__file__).resolve().parent/'fixture'
A,AS,AJ,B,BS='/owned/index.html','/owned/theme.css','/owned/entry.js','/owned/done.html','/owned/done.css'
F=Path('/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf')
NOTO_SHA='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
def digest(data):return hashlib.sha256(data).hexdigest()
assert digest((D/'product-pins.sha256').read_bytes())=='52a7566e22d9124d8a641ef6e1d203bc5ab034a8ff6c00e7cb33d431d3ea6d5a'
PINS=dict((n,h) for h,n in (line.split() for line in (D/'product-pins.sha256').read_text().splitlines()))
FROZEN={}
for route,kind in [(A,'text/html'),(AS,'text/css'),(AJ,'text/javascript'),(B,'text/html'),(BS,'text/css')]:
 name=route.split('/')[-1]; raw=(D/name).read_bytes();assert digest(raw)==PINS[name]
 FROZEN[route]=(kind,raw)
def pin(route):return digest(FROZEN[route][1])
@contextlib.contextmanager
def serve():
 wire=[]
 class Handler(BaseHTTPRequestHandler):
  def do_GET(self):
   wire.append([self.command,self.path])
   name,raw=FROZEN.get(self.path,('text/plain',b''))
   self.send_response(200 if self.path in FROZEN else 404)
   self.send_header('Cache-Control','no-store');self.send_header('Content-Type',name);self.send_header('Content-Length',str(len(raw)))
   self.end_headers();self.wfile.write(raw)
  def log_message(self,*_):pass
 with ThreadingHTTPServer(('127.0.0.1',0),Handler) as s:
  thread=threading.Thread(target=s.serve_forever,kwargs={'poll_interval':0.04},daemon=True);thread.start()
  try:yield s.server_port,wire
  finally:s.shutdown();thread.join(timeout=3)
def args(exe,port):
 return [str(exe),str(port),'--document-path',A,'--local-journey','--font-regular',str(F),
         '--owned-classic-route',A,pin(A),AS,pin(AS),AJ,pin(AJ),str(len(FROZEN[AJ][1])),
         '--owned-static-route',B,pin(B),BS,pin(BS)]
def receive(child,cmd=None):
 if cmd:
  child.stdin.write(json.dumps(cmd,separators=(',',':')).encode()+b'\n')
  child.stdin.flush()
 with selectors.DefaultSelector() as sel:
  sel.register(child.stdout,selectors.EVENT_READ); assert sel.select(timeout=8),'CLI timeout'
 line=child.stdout.readline()
 assert line,'CLI stopped before publishing a result'
 return json.loads(line)
def command(child,frame,operation,**kw):
 return receive(child,{'command':operation,'revision':frame['revision'],**kw})
def rendered_link(row):
 frame=row['frame']
 row_actions=frame['actions'];assert len(row_actions)==1
 a=row_actions[0]
 colors={x.get('fill') for x in ET.fromstring(frame['svg']).findall(".//*[@data-kind='trusted-glyph']")}
 color,=colors
 return {'path':row['path'],'link':[a['name'],a['href'],a['rect'],color]}
