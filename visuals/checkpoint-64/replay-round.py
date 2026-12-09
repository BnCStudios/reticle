#!/usr/bin/env python3
"""Replay the same ten public snapshots with an explicit loopback-only response table."""
import argparse, hashlib, importlib.util, json, os, re, subprocess, tempfile
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
from urllib.parse import urlsplit

def sha(b): return hashlib.sha256(b).hexdigest()

def load(path):
    s=importlib.util.spec_from_file_location('site_original', path)
    m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m

def held_bootstrap(ws, doc):
    d=ws/'dashboard-static-v24'
    expected={
      'new-dashboard.html':'d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c',
      'bootstrap.min.css':'9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d',
      'dashboard.css':'36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d'}
    bodies={n:(d/n).read_bytes() for n in expected}
    assert all(sha(v)==expected[k] for k,v in bodies.items()) and bodies['new-dashboard.html']==doc
    return {'/docs/5.3/dist/css/bootstrap.min.css':bodies['bootstrap.min.css'],
            '/docs/5.3/examples/dashboard/dashboard.css':bodies['dashboard.css']}

def run_one(m, exe, raw, site, assets, out, key, profile):
    u=urlsplit(site.get('final_url') or site['url'])
    assert u.scheme=='https' and u.netloc and not u.username
    path=u.path or '/'
    if u.query: path+='?'+u.query
    requests=[]
    allowed={path:('text/html; charset=UTF-8',raw),**{k:('text/css; charset=UTF-8',v) for k,v in assets.items()}}
    class Local(BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def do_GET(self):
            resource=allowed.get(self.path)
            requests.append(dict(path=self.path[:1200],status=200 if resource else 404))
            if not resource:
                self.send_response(404);self.send_header('Content-Length','0');self.end_headers();return
            content,body=resource
            self.send_response(200);self.send_header('Content-Type',content)
            self.send_header('Content-Length',str(len(body)));self.send_header('Connection','close');self.end_headers()
            try:self.wfile.write(body)
            except BrokenPipeError:pass
    with ThreadingHTTPServer(('127.0.0.1',0),Local) as server:
        t=Thread(target=server.serve_forever,kwargs={'poll_interval':0.05},daemon=True);t.start()
        try:
            with tempfile.TemporaryDirectory(prefix='zig-site-loop-') as td:
                env={'PATH':'/usr/bin:/bin','HOME':td,'LANG':'C.UTF-8','LC_ALL':'C.UTF-8'}
                args=[str(exe),str(server.server_port),'--document-path',path,'--viewport','1280','800','--certify-static','--fixed-first-frame','--standards-body-flow']
                try: code,stdout,stderr=m.bounded_process(args,env=env,cwd=td,timeout=15)
                except subprocess.TimeoutExpired:
                    return dict(key=key,profile=profile,site=site['name'],status='timeout',requests=requests)
                reason=stderr.decode('utf-8','replace').splitlines()
                if code or not stdout:
                    return dict(key=key,profile=profile,site=site['name'],status='no-frame',exit=code,
                       first_error=reason[0][:400] if reason else 'NoSnapshot',
                       diagnostics=[line[:400] for line in reason[1:4]],stdout_bytes=len(stdout),requests=requests)
                if len(stdout)>m.MAX_SNAPSHOT: return dict(key=key,profile=profile,site=site['name'],status='no-verified-frame',first_error='SnapshotTooLarge')
                try:
                    j=json.loads(stdout); dims=(j['viewport']['width'],j['viewport']['height'])
                    if dims!=(1280,800): raise ValueError('ViewportMismatch')
                    sv=m.verify_svg(j['svg'],dims)
                    s=Path(td)/'frame.svg';p=Path(td)/'frame.png';s.write_text(j['svg'])
                    r,_,_=m.bounded_process(['/usr/bin/inkscape',str(s),'--batch-process','--export-area-page',
                        '--export-type=png','--export-width=1280','--export-height=800',f'--export-filename={p}'],env=env,cwd=td,timeout=20)
                    if r or not p.is_file():raise ValueError('RasterizationFailed')
                    png=p.read_bytes();assert m.png_size(png)==dims
                except (ValueError,KeyError,AssertionError,OverflowError,subprocess.TimeoutExpired) as e:
                    return dict(key=key,profile=profile,site=site['name'],status='no-verified-frame',first_error=str(e)[:100],requests=requests)
                file=f'{key}-{profile}.png';(out/file).write_bytes(png)
                return dict(key=key,profile=profile,site=site['name'],status='frame',png=file,png_sha256=sha(png),
                       svg_nodes=sv,actions=len(j.get('actions',[])),requests=requests)
        finally:server.shutdown();t.join(5)

def main():
    p=argparse.ArgumentParser();p.add_argument('--workspace',type=Path,required=True);p.add_argument('--native',type=Path,required=True);p.add_argument('--out',type=Path,required=True)
    a=p.parse_args(); a.out.mkdir(exist_ok=False,parents=True);ws=a.workspace.resolve();exe=a.native.resolve()
    m=load(ws/'site-comparison-v23/replay.py'); _, pages=m.load_original(ws/'site-comparison-v17')
    rows=[]
    for site,raw in pages:
        key=Path(site['chromium_png']).stem
        r=run_one(m,exe,raw,site,{},a.out,key,'archive-top-level-only')
        rows.append(r);print(r['site'],r['status'],r.get('first_error',''),flush=True)
        if key=='bootstrap-dashboard':
            aux=held_bootstrap(ws,raw)
            r=run_one(m,exe,raw,site,aux,a.out,key,'held-stylesheets')
            r['asset_sha256']={k:sha(v) for k,v in aux.items()};rows.append(r)
            print(r['site'],r['profile'],r['status'],r.get('first_error',''),flush=True)
    doc=dict(renderer_sha256=sha(exe.read_bytes()),viewport=[1280,800],profile='certified-static-fixed-first-frame-standards-body',
      original_manifest_sha256=m.MANIFEST_SHA,held_page_hashes={Path(s['chromium_png']).stem:sha(raw) for s,raw in pages},results=rows)
    (a.out/'round.json').write_text(json.dumps(doc,indent=2)+'\n')
if __name__=='__main__':main()
