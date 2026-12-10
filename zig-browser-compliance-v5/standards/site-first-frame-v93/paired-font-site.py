#!/usr/bin/env python3
"""Replay the exact archived homepage with authenticated host font files; no edits."""
import argparse, hashlib, importlib.util, json, os, subprocess, tempfile
from pathlib import Path
from urllib.parse import urlsplit
from io import BytesIO
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for name in ('renderer','original','css-index','css-assets','font-index','sfnt-index','font-assets','pair','chromium','harness','output'):
 p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
origin='https://www.mozilla.org';doc='/en-US/';url=origin+doc
row=next(r for r in json.loads(a.css_index.read_bytes())['rows'] if r['url']==url)
root=a.original.read_bytes()
assert len(root)==113342 and pair.sha(root)==row['main_html_sha256']=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
routes={doc:root};pair.DOC=doc
pair.ASSETS={doc:('unchanged.html','text/html',pair.sha(root))}
for r in row['ordered_stylesheet_occurrences']:
 pin=r['known_pin']; path=urlsplit(r['url']).path; blob=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
 assert len(blob)==pin['bytes'] and pair.sha(blob)==pin['sha256']
 routes[path]=blob;pair.ASSETS[path]=(Path(path).name,'text/css',pin['sha256'])
fonts=json.loads(a.font_index.read_bytes())
sfnts=json.loads(a.sfnt_index.read_bytes())['results']
faces=[('MozillaHeadline-Regular.','Mozilla Headline',400),('MozillaHeadline-SemiBold.','Mozilla Headline',600),
       ('MozillaText-Regular.','Mozilla Text',400),('MozillaText-SemiBold.','Mozilla Text',600),('MozillaText-Bold.','Mozilla Text',700),
       ('MozillaText-Italic.','Mozilla Text',400),('MozillaText-SemiBoldItalic.','Mozilla Text',600),('MozillaText-BoldItalic.','Mozilla Text',700)]
flags=[]; used=[]; encoded_fonts={}
for prefix,family,weight in faces:
 rf,=[f for f in fonts if f['name'].removeprefix('font-').startswith(prefix)]
 sf,=[f for f in sfnts if f['url']==rf['url']]
 path=urlsplit(rf['url']).path
 source=(a.font_assets/rf['name']).resolve(strict=True); prepared=(a.font_assets/'sfnt'/sf['sfnt_name']).resolve(strict=True)
 assert pair.sha(source.read_bytes())==rf['sha256'] and pair.sha(prepared.read_bytes())==sf['sfnt_sha256']
 encoded_fonts[path]=source.read_bytes()
 flags+=['--capture-font-face-italic' if 'Italic.' in prefix else '--capture-font-face',family,str(weight),path,rf['sha256'],sf['sfnt_sha256'],str(source),str(prepared)]
 used.append(dict(url=rf['url'],family=family,weight=weight,style='italic' if 'Italic.' in prefix else 'normal',original_sha256=rf['sha256'],decoded_sha256=sf['sfnt_sha256']))
h=pair.import_fixture(a.harness.resolve())
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
assert tuple(pair.VIEW)==(1280,800)
proof=['--capture-unavailable-local-font','Helvetica Neue','622a3a201e5fb9d3e2863e9968bcda82c4665315b68650358e3925c9ef0bc117']
output=a.output.resolve()
output.mkdir(parents=True,exist_ok=False)
target=a.renderer.resolve(strict=True)
native_sha=pair.sha(target.read_bytes())
used_paths=[];blocked=set()
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
        args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(viewport={'width':1280,'height':800},device_scale_factor=1,
        java_script_enabled=False,offline=True,service_workers='block',color_scheme='light')
    def load(q):
        u=urlsplit(q.request.url)
        if u.scheme!='https' or u.netloc!=urlsplit(origin).netloc or u.query:
            blocked.add(q.request.url);q.abort();return
        if u.path in routes:
            headers={"Content-Type":pair.ASSETS[u.path][1]+"; charset=utf-8"}
            if u.path==doc:
                headers["Content-Security-Policy"]="default-src 'none'; style-src 'self' 'unsafe-inline'; font-src 'self'; script-src 'none'; base-uri 'none'; object-src 'none'"
            used_paths.append(u.path);q.fulfill(status=200,body=routes[u.path],headers=headers);return
        if u.path in encoded_fonts:
            used_paths.append(u.path);q.fulfill(status=200,body=encoded_fonts[u.path],content_type="font/woff2");return
        blocked.add(q.request.url);q.abort()
    c.route("**/*",load)
    page=c.new_page();resp=page.goto(url,wait_until='load')
    assert resp and resp.ok and page.url==url
    page.evaluate("() => document.fonts.ready.then(() => true)")
    proof_boxes=page.evaluate("""() => {
      const out={};
      for (const s of ['header','main','h1','h2.m24-c-intro-title']) {
        const e=document.querySelector(s);if(!e)continue;
        const r=e.getBoundingClientRect(),c=getComputedStyle(e);
        out[s]={txt:e.matches('h1,h2')?e.textContent.trim():null,
          rect:[r.x,r.y,r.width,r.height],display:c.display,font:c.fontFamily};
      }
      return out;
    }""")
    raw_reference=page.screenshot(timeout=15000)
    c.close();b.close()
assert all(k in used_paths for k in routes), used_paths
assert any(k in encoded_fonts for k in used_paths), used_paths
assert h.png_size(raw_reference)==tuple(pair.VIEW)
opts=['--capture-origin',origin,'--document-path',doc,'--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800']
for route in list(routes)[1:]:opts+=['--capture-sheet',route]
with pair.loopback(routes) as (port,seen), tempfile.TemporaryDirectory(prefix='exact-font-compare-') as temp:
    root_temp=Path(temp)
    env={'HOME':temp,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'}
    with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
        native=subprocess.run([str(target),str(port),*opts,*flags,*proof],
             stdout=stdout,stderr=stderr,timeout=60,stdin=subprocess.DEVNULL,env=env,cwd=temp)
        stdout.seek(0); stderr.seek(0)
        buf=stdout.read(h.MAX_SNAPSHOT+1); warning=stderr.read(16384).decode('utf-8','replace')
    assert seen==list(routes) and pair.sha(target.read_bytes())==native_sha
    n=dict(exit=native.returncode,stdout_bytes=len(buf),stderr=warning,requests=list(seen))
    if native.returncode:
        assert not buf
        n['status']='rejected'
    else:
        assert 0<len(buf)<=h.MAX_SNAPSHOT
        snap=json.loads(buf)
        assert (snap['viewport']['width'],snap['viewport']['height'])==pair.VIEW
        h.verify_svg(snap['svg'],pair.VIEW)
        native_svg=root_temp/'native.svg'; native_svg.write_text(snap['svg']); native_png=root_temp/'native.png'
        subprocess.run(['/usr/bin/inkscape',str(native_svg),'--batch-process','--export-area-page',
            '--export-type=png','--export-width=1280','--export-height=800',f'--export-filename={native_png}'],
            capture_output=True,check=True,env=env,cwd=temp,timeout=40)
        raw_native=native_png.read_bytes()
        with Image.open(BytesIO(raw_native)) as x, Image.open(BytesIO(raw_reference)) as y:
            assert x.format=='PNG' and x.size==y.size==pair.VIEW
            nx=x.convert('RGB'); cy=y.convert('RGB')
            n['status']='flat_no_content' if all(lo==hi for lo,hi in nx.getextrema()) else 'rendered_nonblank'
            n['png_sha256']=pair.sha(raw_native);n['rgb_sha256']=pair.sha(nx.tobytes())
            if n['status']=='rendered_nonblank':
                delta=ImageChops.difference(nx,cy)
                n['different_pixels']=sum(bool(any(px)) for px in delta.getdata())
                (output/'native-www.mozilla.org.png').write_bytes(raw_native)
                (output/'chromium-www.mozilla.org.png').write_bytes(raw_reference)
result=dict(schema=1,url=url,renderer_sha256=native_sha,resources={origin+k:pair.sha(v) for k,v in routes.items()},
  pinned_font_assets=used,local_reference_evidence_sha256=proof[-1],native=n,
  chromium={'sha256':pair.CHROMIUM_SHA,'png_sha256':pair.sha(raw_reference),'requests':used_paths,'blocked':sorted(blocked),'landmarks':proof_boxes},
  scope='Exact archived HTML, CSS, and pinned downloadable fonts; no site script execution; other network requests unserved.')
(output/'report.json').write_text(json.dumps(result,indent=2)+'\n')
print(n['status'],warning.strip().splitlines()[-1:] if warning else [])
