#!/usr/bin/env python3
"""Check untouched passive stock WPT ratio reftests and authored full-raster evidence."""
from pathlib import Path, PurePosixPath
import argparse,gzip,re, subprocess,hashlib,html.parser,json,io,tempfile,posixpath
from PIL import Image
from playwright.sync_api import sync_playwright
WORK=Path.cwd()
CORPUS=WORK/'wpt-css-corpus-v12'
REV='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME_SHA='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
WPT=CORPUS/('wpt-'+REV)
CHROME=next((WORK/'chromium-reference-local').rglob('chrome-headless-shell-linux64/chrome-headless-shell')).resolve()
FONTS=Path('/usr/share/fonts/truetype/noto')
BASEURL='https://fixture.invalid'
CSP="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; object-src 'none'"
SIZE=(800,600)
def sha(b):return hashlib.sha256(b).hexdigest()
class Stock(html.parser.HTMLParser):
    links=[]
    unsafe=False
    def __init__(self,b):
        super().__init__();self.links=[];self.unsafe=False;self.feed(b.decode())
    def handle_starttag(self,tag,attr):
        a=dict(attr)
        if tag=='link':
            rel=a.get('rel','').lower()
            if rel=='match':
                self.links.append(a.get('href'))
            elif rel not in {'author','help'}:
                self.unsafe=True
        if tag in {'script','img','input','iframe','object','embed','video','audio','base','a','svg','math','form'} or any(k.startswith('on') for k in a) or (tag=='meta' and 'http-equiv' in a):
            self.unsafe=True
    handle_startendtag=handle_starttag

def attest():
    d=json.loads((CORPUS/'css-file-catalog.json').read_text())
    assert d['revision']==REV
    return d

def rgb_png(raw):
    img=Image.open(io.BytesIO(raw)).convert('RGB');assert img.size==SIZE
    if len(img.getcolors(2) or []) == 1: raise ValueError("blank raster")
    return sha(img.tobytes())

def native(bin,b,path,with_font=True):
    argv=[str(bin),'snapshot','--certify-static','--standards-body-flow','--viewport',*map(str,SIZE), '--static-xhtml' if path.endswith(('.xht','.xhtml')) else '--recover-static-html']
    if with_font: argv+=['--font-regular',str(FONTS/'NotoSans-Regular.ttf'),'--font-bold',str(FONTS/'NotoSans-Bold.ttf')]
    p=subprocess.run(argv,input=b,capture_output=True,timeout=20)
    if p.returncode:
        assert not p.stdout
        return {'status':'refused','error':p.stderr.decode().strip()[-1200:]}
    snap=json.loads(p.stdout)
    with tempfile.TemporaryDirectory() as root:
        svg=Path(root)/'frame.svg'; png=Path(root)/'frame.png'
        svg.write_text(snap['svg']);subprocess.run(['inkscape',str(svg),f'--export-filename={png}'],check=True,capture_output=True,timeout=20)
        return {'status':'rendered','rgb':rgb_png(png.read_bytes()),'snapshot':sha(p.stdout)}
def chromium(chromium,data,path,selector=None):
    c=chromium.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport=dict(zip(('width','height'),SIZE)),device_scale_factor=1)
    u=BASEURL+'/'+path
    blocked=[]
    def route(r):
        if r.request.url==u:
            r.fulfill(status=200,body=data,headers={'content-type':'application/xhtml+xml' if path.endswith(('.xht','.xhtml')) else 'text/html','content-security-policy':CSP})
        else:
            blocked.append(r.request.url);r.abort()
    c.route('**/*',route)
    try:
        p=c.new_page();assert p.goto(u).ok
        out={'rgb':rgb_png(p.screenshot())}
        if selector:
            out['geometry']=p.locator(selector).evaluate_all("(es)=>es.map(e=>{const r=e.getBoundingClientRect();return [r.x,r.y,r.width,r.height]})")
        assert not blocked,blocked
        return out
    finally:c.close()
def document(body):
    return ('<!doctype html><style>body{margin:0;background:white}</style>'+body).encode()
def authored(chromium,base,cand):
    cases={
        'ordinary-definite-block-gives-inline':('<div class="box" style="height:90px;aspect-ratio:3/2;background:red"></div>',[[0,0,135,90]]),
        'box-border-insets-not-content-ratio':('<div class="box" style="height:90px;aspect-ratio:3/2;box-sizing:border-box;padding:8px 5px;border:2px solid black;background:red"></div>',[[0,0,135,90]]),
        'percentage-height-local-definite-basis':('<div class="box" style="height:120px;width:300px;background:silver"><div class="box" style="height:50%;aspect-ratio:3/2;background:red"></div></div>',[[0,0,300,120],[0,0,90,60]]),
        'percentage-height-indefinite-block-behaves-auto':('<div class="box" style="width:90px;background:silver"><div class="box" style="height:50%;aspect-ratio:3/2;background:red"></div></div>',[[0,0,90,60],[0,0,90,60]]),
        'content-minimum-preserves-definite-inner-child':('<div class="box" style="height:60px;aspect-ratio:1/2;background:red"><div class="box" style="width:70px;height:20px;background:blue"></div></div>',[[0,0,70,60],[0,0,70,20]]),
        'auto-inline-min-is-not-transferred-block-cap':('<div class="box" style="height:200px;max-height:80px;aspect-ratio:1/2;background:red"><div class="box" style="width:70px;height:20px;background:blue"></div></div>',[[0,0,70,80],[0,0,70,20]]),
        'transferred-block-min-yields-to-authored-inline-max':('<div class="box" style="height:30px;min-height:70px;max-width:100px;aspect-ratio:2/1;background:red"></div>',[[0,0,100,70]]),
        'transferred-block-max-yields-to-authored-inline-min':('<div class="box" style="height:100px;max-height:80px;min-width:80px;aspect-ratio:1/2;background:red"></div>',[[0,0,80,80]]),
        'preferred-inline-and-block-remain-independent':('<div class="box" style="width:100px;height:45px;max-height:40px;min-width:120px;aspect-ratio:4/1;background:red"></div>',[[0,0,120,40]]),
        'empty-intrinsic-width-uses-determined-ratio':('<div class="box" style="width:min-content;height:50px;aspect-ratio:2/1;background:red"></div>',[[0,0,100,50]]),
    }
    negatives={
        'nested-intrinsic-needs-recursive-flow-proof':'<div style="height:60px;aspect-ratio:1/2;background:red"><div style="width:70px;height:20px"><div style="width:90px;height:10px;background:blue"></div></div></div>',
        'cyclic-percent-child-minimum-indeterminate':'<div style="height:60px;aspect-ratio:1/2;background:red"><div style="width:100%;height:20px;background:blue"></div></div>',
        'unproved-inline-overrun':'<div style="height:60px;max-width:40px;aspect-ratio:1/2;background:red"><div style="width:70px;height:20px;background:blue"></div></div>',
        'unproved-fractional-ratio-transfer':'<div style="height:61px;aspect-ratio:1/2;background:red"></div>',
    }
    good={};bad={}
    for name,(inp,want) in cases.items():
        data=document(inp); path=f'{name}.html'
        c=chromium_ref=globals()['chromium'](chromium,data,path,'.box')
        r=native(cand,data,path)
        assert c['geometry']==want,(name,c,want)
        assert r.get('rgb')==c['rgb'],(name,c,r)
        good[name]={'raw_sha':sha(data),'chromium':c,'candidate':r,'baseline':native(base,data,path)}
    for name,inp in negatives.items():
        data=document(inp)
        r=native(cand,data,name+'.html')
        assert r['status']=='refused',(name,r)
        bad[name]=r
    return {'authored':good,'negative':bad}

def main():
    p=argparse.ArgumentParser()
    for k in ('baseline','candidate','prior','output'):p.add_argument('--'+k,type=Path,required=True)
    p.add_argument('--no-authored',action='store_true')
    q=p.parse_args()
    assert sha(CHROME.read_bytes())==CHROME_SHA
    d=attest(); blobs={r['path']:r['blob'] for r in d['files']}
    blob=lambda b:hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
    base,cand=[x.resolve() for x in (q.baseline,q.candidate)]
    prior=set(json.loads(q.prior.read_text())['verified_urls'])
    family=WPT/'css/css-sizing/aspect-ratio'
    scored=[]
    catalog=[]
    for test in sorted(family.glob('abspos-*.html')):
        tpath=test.relative_to(WPT).as_posix()
        traw=test.read_bytes();ts=Stock(traw)
        if ts.unsafe or len(ts.links)!=1 or not ts.links[0]:continue
        link=ts.links[0]
        if any(x in link for x in ('#','?','\\','\x00',':')) or link.startswith('/'): continue
        rp=posixpath.normpath(posixpath.join(posixpath.dirname(tpath),link))
        if not rp.startswith('css/'):continue
        ref=WPT/rp
        if not ref.is_file():continue
        rraw=ref.read_bytes();rs=Stock(rraw)
        if rs.unsafe or rs.links or any(re.search(rb'@import|url\s*\(',raw,re.I) for raw in (traw,rraw)):continue
        assert blob(traw)==blobs[tpath] and blob(rraw)==blobs[rp]
        catalog.append((tpath,traw,rp,rraw))
    result={'revision':REV,'denominator':40514,'native_sha':sha(cand.read_bytes()),'baseline_sha':sha(base.read_bytes()),'chromium_sha':CHROME_SHA,'stock':[],'new_verified_ids':scored}
    with sync_playwright() as pw:
        ch=pw.chromium.launch(executable_path=str(CHROME),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
        for tp,t,rp,r in catalog:
            ba,br=[native(base,x,p) for p,x in ((tp,t),(rp,r))]
            ca,cr=[native(cand,x,p) for p,x in ((tp,t),(rp,r))]
            row={'url':'/'+tp,'ref':'/'+rp,'sha':list(map(sha,(t,r))),'git_blobs':list(map(blob,(t,r))),'v91':[ba,br],'candidate':[ca,cr]}
            if ca.get('rgb') is not None and ca.get('rgb')==cr.get('rgb'):
                a=chromium(ch,t,tp);b=chromium(ch,r,rp);row['chromium']=[a,b]
                if a['rgb']==b['rgb'] and '/'+tp not in prior:
                    scored.append('/'+tp)
            result['stock'].append(row)
            print(tp.rsplit('/',1)[-1],*[x.get('status') for x in (ba,br,ca,cr)],row.get('url') in scored,flush=True)
        if not q.no_authored:
            result.update(authored(ch,base,cand))
    q.output.write_bytes(gzip.compress(json.dumps(result,sort_keys=True,separators=(',',':')).encode(),mtime=0))
    print(len(catalog),len(scored))
if __name__=='__main__':main()
