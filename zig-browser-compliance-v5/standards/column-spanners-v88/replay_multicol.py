"""Pinned, untouched CSS multicol reftests (all relations for a test)."""
from __future__ import annotations
import argparse, collections, concurrent.futures, hashlib, io, json, re, subprocess
from html.parser import HTMLParser
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from urllib.parse import unquote,urlsplit
from PIL import Image

REV='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
FONT='89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d'
FONT_BOLD='e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5'
AHEM='b719ecb31c5b21fc573c03f6421c74ac63c271a5a3ff841e34f9705fb94b8448'
VIEW=(800,600)
SCOPE='css/css-multicol/'
def sha(raw):return hashlib.sha256(raw).hexdigest()
def blob(raw):return hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()
class Links(HTMLParser):
    def __init__(self, raw):super().__init__();self.refs=[];self.bad=False;self.feed(raw.decode('utf-8','strict'))
    def handle_starttag(self, name, attrs):
        attr=dict(attrs)
        if (name in {'script','iframe','object','embed','img','source','video','audio','input','svg','base'} or
                any(k.startswith('on') for k in attr) or 'src' in attr):self.bad=True
        if name!='link':return
        rel=(attr.get('rel') or '').lower()
        if rel in {'match','mismatch'}:self.refs.append((rel,attr.get('href')))
        if rel=='stylesheet' and attr.get('href')!='/fonts/ahem.css':self.bad=True

def experiment(a):
    entries={}
    git=subprocess.check_output(['git','-C',str(a.git),'ls-tree','-r',REV,'--',SCOPE,'css/reference/','fonts/ahem.css','fonts/Ahem.ttf'])
    fill_entries(entries,git)
    def get(path):
        raw=(a.wpt/path).read_bytes()
        assert blob(raw)==entries[path],path
        return raw
    assets={p:get(p) for p in ('fonts/ahem.css','fonts/Ahem.ttf')}
    assert sha(assets['fonts/Ahem.ttf'])==AHEM
    sources={};candidate_ids={};skips=[]
    for p in sorted(x for x in entries if x.startswith(SCOPE) and x.endswith(('.html','.xht'))):
        if '/reference/' in p or '/support/' in p:continue
        try:
            b=get(p);tags=Links(b)
            if tags.bad or re.search(rb'(?i)\burl\s*\(|@import\b', b):
                if tags.refs:skips.append((p,'non-closed-static-source'))
                continue
            if not tags.refs:continue
            lane=[]
            from urllib.parse import urljoin
            for rel, href in tags.refs:
                u=urlsplit(urljoin('http://fixture.invalid/'+p,href or ''))
                n=unquote(u.path.lstrip('/'))
                if u.netloc!='fixture.invalid' or u.query or u.fragment or n not in entries:
                    raise ValueError('nonlocal ref or reference outside pinned corpus scope')
                raw=get(n); deps=Links(raw)
                if deps.bad or re.search(rb'(?i)\burl\s*\(|@import\b',raw):raise ValueError('non-closed reference')
                lane.append({'operator':rel,'ref':n,'ref_blob':entries[n]})
                sources[n]=raw
            sources[p]=b
            candidate_ids[p]=lane
        except (ValueError,UnicodeDecodeError) as e:skips.append((p,str(e)))
    return entries,assets,sources,candidate_ids,skips

def fill_entries(out, listing):
    for l in listing.splitlines():
        row,p=l.split(b'\t')
        _,kind,ident=row.split()
        if kind==b'blob':out[p.decode()]=ident.decode()

def mime(path):
    return {'css':'text/css','ttf':'font/ttf','xht':'application/xhtml+xml'}.get(path.rsplit('.',1)[-1],'text/html; charset=utf-8')

def run(exe,a,p,body,mode,t):
    args=['snapshot','--certify-static','--standards-body-flow','--viewport',*map(str,VIEW),
          '--font-regular',str(a.font),'--font-bold',str(a.bold),
          '--wpt-ahem-css',str(a.wpt/'fonts/ahem.css'),'--wpt-ahem-font',str(a.wpt/'fonts/Ahem.ttf')]
    if mode:args+=['--static-xhtml' if p.endswith('.xht') else '--recover-static-html']
    r=subprocess.run([exe,*args],input=body,capture_output=True,timeout=15)
    if r.returncode:
        assert not r.stdout,('partial',p)
        line=r.stderr.decode().strip().splitlines()
        reason=line[-1].removeprefix('zig-styled-browser: ') if line else 'nonzero'
        if reason=='UncertifiedStylesheet':
            detail=re.search(r'CSS admission refused: normalized rule \d+, byte \d+: (\S+)',r.stderr.decode())
            if detail:reason+=':'+detail[1]
        return {'state':'refused','reason':reason}
    snap=json.loads(r.stdout)
    out=t/(sha(r.stdout)+'.svg');out.write_text(snap['svg'])
    return {'state':'admitted','svg_sha256':sha(out.read_bytes()),'image':out}

def pixels(raw):
    with Image.open(io.BytesIO(raw)) as im:
        assert im.size==VIEW,im.size
        return im.convert('RGB').tobytes()

def raster(path):
    dst=path.with_suffix('.png')
    if not dst.exists():
        p=subprocess.run(['inkscape',str(path),'--export-type=png','--export-filename='+str(dst)],capture_output=True,timeout=10)
        assert p.returncode==0,p.stderr
    return pixels(dst.read_bytes())

def main():
    p=argparse.ArgumentParser()
    for name in ('git','wpt','chromium','baseline','native','font','bold','out'):p.add_argument('--'+name,type=Path,required=True)
    p.add_argument('--prior',type=Path)
    p.add_argument('--jobs',type=int,default=4)
    p.add_argument('--select-id',action='append',default=[])
    p.add_argument('--preflight-only',action='store_true')
    a=p.parse_args()
    assert sha(a.chromium.read_bytes())==CHROME and sha(a.font.read_bytes())==FONT and sha(a.bold.read_bytes())==FONT_BOLD
    entries,assets,sources,cases,skips=experiment(a)
    if a.select_id:
        picked={item.lstrip('/') for item in a.select_id}
        assert picked <= cases.keys(),sorted(picked - cases.keys())
        cases={k:v for k,v in cases.items() if k in picked}
        needed=picked|{r['ref'] for refs in cases.values() for r in refs}
        sources={k:v for k,v in sources.items() if k in needed}
        skips=[]
    if a.prior:
        prior=json.loads(a.prior.read_text())
        credited=set(prior.get('verified_urls',[]))
        assert len(credited)>=2500,len(credited)
    else:credited=set()
    with TemporaryDirectory(prefix='v87-align-') as td:
        t=Path(td)
        modes={p:[True] if p.endswith('.xht') else [False,True] for p in sources}
        def each(p):
            if a.baseline==a.native:
                captures=[run(a.native,a,p,sources[p],m,t) for m in modes[p]]
                return p,[captures,captures]
            return p,[[run(exe,a,p,sources[p],m,t) for m in modes[p]] for exe in (a.baseline,a.native)]
        with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool:
            outputs=dict(pool.map(each,sources))
        def candidate(endpoint,engine):
            return next((f for f in outputs[endpoint][engine] if f['state']=='admitted'),None)
        def picture(endpoint,engine,mode):
            found=next((f for m,f in zip(modes[endpoint],outputs[endpoint][engine]) if m==mode),None)
            return raster(found['image']) if found and found['state']=='admitted' else None
        blocked={};planned={}
        for path,refs in cases.items():
            endpoints=[path,*[r['ref'] for r in refs]]
            # All endpoints must run in the same explicit profile. Mixed XHTML
            # is a different native parser, but promises the corresponding mode.
            modes_here=[True] if any(q.endswith('.xht') for q in endpoints) else [False,True]
            profiles=[m for m in modes_here if all(any(f['state']=='admitted' and n==m for n,f in zip(modes[q],outputs[q][1])) for q in endpoints)]
            if not profiles:
                blocked[path]={q:[f['reason'] if f['state']=='refused' else 'admitted' for f in outputs[q][1]] for q in endpoints}
                continue
            planned[path]=(refs,profiles)
        print('Frozen exact sources',len(sources),'static test roster',len(cases),'admitted all',len(planned),flush=True)
        if a.preflight_only:
            a.out.write_text(json.dumps({'revision':REV,'native_sha256':sha(a.native.read_bytes()),
                'static_roster_count':len(cases),'admitted':sorted(planned),'blocked':blocked,'excluded':skips},sort_keys=True,indent=2)+'\n')
            return
        # Case is credited only if every upstream reference holds in Chromium
        # and in one common candidate mode. Pre-existing credit cannot reappear.
        natives={}
        proofs={}
        def relation(b,c,operator):return (b==c)==(operator=='match')
        for path,(refs,profiles) in planned.items():
            by={}; native_modes=[]
            for mode in profiles:
                plain=picture(path,1,mode)
                evidence=[]
                for rr in refs:
                    other=picture(rr['ref'],1,mode)
                    evidence.append({'ref':rr['ref'],'test':sha(plain),'reference':sha(other),'agrees':relation(plain,other,rr['operator'])})
                by[str(mode)]={'candidate':evidence}
                if all(e['agrees'] for e in evidence):
                    baseline=picture(path,0,mode)
                    earlier=[picture(rr['ref'],0,mode) for rr in refs]
                    by[str(mode)]['baseline_agrees']=baseline is not None and all(b is not None and relation(baseline,b,r['operator']) for r,b in zip(refs,earlier))
                    native_modes.append(mode)
            natives[path]=by
            if native_modes:proofs[path]=native_modes
        print('Candidate upstream relations all hold',len(proofs),flush=True)
        resources={**assets,**sources}
        class Server(BaseHTTPRequestHandler):
            def do_GET(self):
                path=unquote(urlsplit(self.path).path.lstrip('/')); raw=resources.get(path)
                if raw is None:return self.send_error(404)
                self.send_response(200);self.send_header('Content-Type',mime(path));self.send_header('Content-Length',str(len(raw)))
                self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'; script-src 'none'; object-src 'none'")
                self.end_headers();self.wfile.write(raw)
            def log_message(self,*_):pass
        from playwright.sync_api import sync_playwright
        report={}
        with ThreadingHTTPServer(('127.0.0.1',0),Server) as srv:
            thread=Thread(target=srv.serve_forever,daemon=True);thread.start()
            host=f'http://127.0.0.1:{srv.server_port}/'
            try:
                with sync_playwright() as pw:
                    chrome=pw.chromium.launch(executable_path=str(a.chromium),headless=True,chromium_sandbox=True,
                        args=['--disable-background-networking','--no-first-run','--disable-sync','--no-proxy-server',
                              '--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
                    for path,modes_pass in sorted(proofs.items()):
                        refs=cases[path]; allowed={host+path,*[host+ref['ref'] for ref in refs],*[host+x for x in assets]}
                        ctx=chrome.new_context(viewport={'width':VIEW[0],'height':VIEW[1]},device_scale_factor=1,java_script_enabled=False,service_workers='block')
                        seen=[];denied=[]
                        def route(r):
                            seen.append(r.request.url)
                            if r.request.method=='GET' and r.request.url in allowed:r.continue_()
                            else:denied.append(r.request.url);r.abort()
                        ctx.route('**/*',route)
                        def snap(n):
                            page=ctx.new_page()
                            response=page.goto(host+n,wait_until='load',timeout=8000)
                            assert response and response.ok and response.headers['content-type']==mime(n)
                            try:return pixels(page.screenshot(timeout=8000))
                            finally:page.close()
                        try:
                            test=snap(path); evidence=[]
                            for ref in refs:
                                other=snap(ref['ref'])
                                evidence.append({**ref,'test_pixels':sha(test),'reference_pixels':sha(other),'agrees':relation(test,other,ref['operator'])})
                            report[path]={'test_blob':entries[path],'native':natives[path],'chromium':evidence,
                                'verified':not denied and all(x['agrees'] for x in evidence),'routes_denied':denied,'profiles_verified':modes_pass}
                        finally:ctx.close()
                    chrome.close()
            finally:srv.shutdown();thread.join()
    new_verified=['/'+n for n,r in sorted(report.items()) if r['verified'] and '/'+n not in credited and
                  not any(v.get('baseline_agrees') for v in r['native'].values())]
    result={'revision':REV,'baseline_sha256':sha(a.baseline.read_bytes()),'native_sha256':sha(a.native.read_bytes()),
        'chromium_sha256':CHROME,'prior_sha256':sha(a.prior.read_bytes()) if a.prior else None,'viewport':VIEW,'denominator':40514,
        'static_roster_count':len(cases),'excluded':skips,'blocked':blocked,'native':natives,'chromium':report,
        'new_verified_ids':new_verified}
    a.out.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n')
    print('Exact new originals',len(new_verified),new_verified)
if __name__=='__main__':main()
