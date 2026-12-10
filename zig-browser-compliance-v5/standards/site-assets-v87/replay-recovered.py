#!/usr/bin/env python3
"""Four exact archived documents and independently SHA-pinned recovered same-origin CSS, scripts off."""
import concurrent.futures, importlib.util, json, hashlib, argparse
from pathlib import Path
from urllib.parse import urlsplit
import os, subprocess, tempfile, re
from PIL import Image,ImageChops
from io import BytesIO
P=argparse.ArgumentParser()
for n in ('workspace','dashboard-tool','manifest','assets','renderer','out'): P.add_argument('--'+n,type=Path,required=True)
P.add_argument('--chromium',type=Path)
a=P.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool)
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
h=pair.import_fixture(a.workspace/'site-comparison-v23/replay.py')
history, originals=h.load_original(a.workspace/'site-comparison-v17')
orig_by_url={r['final_url']:(r,b) for r,b in originals}
sites=['https://react.dev/','https://www.mozilla.org/en-US/','https://tailwindcss.com/docs/installation/using-vite','https://vercel.com/']
manifest=json.loads(a.manifest.read_bytes())
assert manifest['manifest']==h.MANIFEST_SHA
a.out.mkdir(exist_ok=False,parents=True)
r=[]
for item in manifest['rows']:
    url=item['final_url']
    if url not in sites:continue
    m,b=orig_by_url[url]; doc=urlsplit(url).path
    assert hashlib.sha256(b).hexdigest()==m['main_html_sha256']==item['main_html_sha256']
    pair.ORIGIN='https://'+urlsplit(url).hostname
    pair.DOC=doc
    routes={doc:b}
    for css in item['ordered_stylesheet_occurrences']:
        pin=css['known_pin']; asset_url=css['url']
        assert asset_url.startswith(pair.ORIGIN+'/')
        path=asset_url[len(pair.ORIGIN):]; data=(a.assets/('asset-'+pin['sha256'])).read_bytes()
        assert len(data)==pin['bytes'] and pair.sha(data)==pin['sha256']
        routes[path]=data
    pair.ASSETS={p:(Path(p).name,('text/html' if p==doc else 'text/css'),pair.sha(data)) for p,data in routes.items()}
    args=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800','--document-path',doc,'--capture-origin',pair.ORIGIN]
    if url=='https://vercel.com/': args+=['--expand-captured-css-budget']
    for route in routes:
        if route!=doc: args+=['--capture-sheet',route]
    result=dict(url=url,assets={pair.ORIGIN+p:pair.sha(data) for p,data in routes.items()}, options=args)
    with pair.loopback(routes) as (port,seen), tempfile.TemporaryDirectory(prefix='native-linked-') as d:
        env={'PATH':'/usr/bin:/bin','HOME':d,'LC_ALL':'C.UTF-8'}
        with tempfile.TemporaryFile() as stdout:
            p=subprocess.run([str(a.renderer.resolve(strict=True)),str(port),*args],env=env,cwd=d,timeout=60,
                             stdin=subprocess.DEVNULL,stderr=subprocess.PIPE,stdout=stdout)
            stdout.seek(0)
            out=stdout.read(h.MAX_SNAPSHOT+1)
        result.update(exit=p.returncode,stderr=p.stderr.decode('utf-8'),stdout_bytes=len(out),requests=list(seen))
        assert seen==list(routes)[:len(seen)]
        if p.returncode:
            assert not out
            result['status']='rejected'
        else:
            docu=json.loads(out)
            assert (docu['viewport']['width'],docu['viewport']['height'])==pair.VIEW
            elems=h.verify_svg(docu['svg'],pair.VIEW)
            local=Path(d)/'frame.svg';local.write_text(docu['svg'])
            picture=a.out.resolve()/f"zig-{urlsplit(url).hostname}.png"
            subprocess.run(['/usr/bin/inkscape',str(local),'--batch-process','--export-area-page','--export-type=png',
                            f'--export-filename={picture}'],env=env,cwd=d,timeout=20,check=True,capture_output=True)
            assert h.png_size(picture.read_bytes())==pair.VIEW
            result.update(status='rendered',png_sha=pair.sha(picture.read_bytes()),svg_elements=elems,actions=len(docu.get('actions',[])))
    if a.chromium:
        assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
        data,info=pair.chromium(a.chromium.resolve(),routes)
        result['chromium']=info
        if result['status']=='rendered':
            (a.out/f"chromium-{urlsplit(url).hostname}.png").write_bytes(data)
    r.append(result)
print(json.dumps(dict(schema=1,scope='Historical HTML unchanged. Offline same-origin stylesheet-only replay. All recovered CSS digests are the prior response pins. Not a live site or standards score.',renderer_sha256=pair.sha(a.renderer.read_bytes()),results=r),indent=2))
