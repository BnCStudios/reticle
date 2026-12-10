#!/usr/bin/env python3
"""Replay ten frozen top-level captures, and exact complete same-origin CSS where held."""
import argparse, importlib.util, json, os, subprocess, tempfile
from io import BytesIO
from pathlib import Path
from urllib.parse import urlsplit
from PIL import Image, ImageChops
p=argparse.ArgumentParser(description=__doc__)
for name in ('workspace','manifest','assets','renderer','chromium','dashboard-tool','out'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
root=a.workspace.resolve(strict=True)
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool.resolve(strict=True))
pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
h=pair.import_fixture(root/'site-comparison-v23/replay.py')
arch, originals=h.load_original(root/'site-comparison-v17')
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
manifest=json.loads(a.manifest.read_bytes())
assert manifest['manifest']==h.MANIFEST_SHA
assert len(originals)==10 and len(manifest['rows'])==10
by_doc={r['final_url']:r for r in manifest['rows']}
a.out.mkdir(parents=True,exist_ok=False)
binary=a.renderer.resolve(strict=True)
original_sha=pair.sha(binary.read_bytes())
with tempfile.TemporaryDirectory(prefix='ten-site-only-') as temp:
    out=Path(temp)/'originals'
    h.replay(arch,originals,binary,Path('/usr/bin/inkscape'),out,('desktop',),30)
    top=json.loads((out/'observations.json').read_bytes())
    assert top['zig_executable_sha256']==original_sha
cache={x['final_url']:x['desktop'] for x in top['results']}
rows=[]
def native(assets,flags):
    d=pair.DOC
    opts=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800',
          '--document-path',d,'--capture-origin',pair.ORIGIN,*flags]
    for path in assets:
        if path!=d:opts.extend(('--capture-sheet',path))
    with pair.loopback(assets) as (port,seen),tempfile.TemporaryDirectory(prefix='six-linked-zig-') as tmp:
        env={'PATH':'/usr/bin:/bin','HOME':tmp,'LC_ALL':'C.UTF-8'}
        with tempfile.TemporaryFile() as out:
            q=subprocess.run([str(binary),str(port),*opts],env=env,cwd=tmp,timeout=30,
                             stdin=subprocess.DEVNULL,stderr=subprocess.PIPE,stdout=out)
            out.seek(0)
            buf=out.read(h.MAX_SNAPSHOT+1)
        assert seen==list(assets)[:len(seen)]
        info=dict(exit=q.returncode,stdout_bytes=len(buf),requests=list(seen),stderr=q.stderr.decode('utf-8','replace'))
        if q.returncode:
            assert not buf
            return dict(info,status='rejected'),None
        assert seen==list(assets) and len(buf)<=h.MAX_SNAPSHOT
        snapshot=json.loads(buf)
        assert (snapshot['viewport']['width'],snapshot['viewport']['height'])==pair.VIEW
        h.verify_svg(snapshot['svg'],pair.VIEW)
        svg=Path(tmp)/'frame.svg';png=Path(tmp)/'frame.png'
        svg.write_text(snapshot['svg'])
        subprocess.run(['/usr/bin/inkscape',str(svg),'--batch-process','--export-area-page','--export-type=png',
                        '--export-width=1280','--export-height=800',f'--export-filename={png}'],
                        env=env,cwd=tmp,check=True,capture_output=True,timeout=20)
        raw=png.read_bytes()
        with Image.open(BytesIO(raw)) as pic:
            assert pic.size==pair.VIEW and pic.format=='PNG'
            rgb=pic.convert('RGB')
            flat=all(low==high for low,high in rgb.getextrema())
            info.update(status='flat_no_content' if flat else 'rendered_nonblank',png_sha256=pair.sha(raw),
                        rgb_sha256=pair.sha(rgb.tobytes()),actions=len(snapshot['actions']))
        return info,raw

for historical,body in originals:
    url=historical['final_url']
    meta=by_doc[url]
    assert pair.sha(body)==historical['main_html_sha256']==meta['main_html_sha256']
    row=dict(url=url,main_html_sha256=pair.sha(body),top_level_only=cache[url])
    links=meta['ordered_stylesheet_occurrences']
    recovered=[x for x in links if x['known_pin'] and (a.assets/('asset-'+x['known_pin']['sha256'])).is_file()]
    row.update(stylesheet_occurrences=len(links),exact_occurrences=len(recovered))
    if not links or len(recovered)!=len(links):
        row['linked_replay']=dict(status='not_run_incomplete_pins')
        rows.append(row);continue
    u=urlsplit(url)
    assert u.scheme=='https' and u.path and not u.query and not u.fragment
    pair.ORIGIN='https://'+u.netloc
    pair.DOC=u.path
    pins={u.path:body}
    for x in recovered:
        src=x['url'];pin=x['known_pin']
        assert src.startswith(pair.ORIGIN+'/')
        data=(a.assets/('asset-'+pin['sha256'])).read_bytes()
        assert len(data)==pin['bytes'] and pair.sha(data)==pin['sha256']
        pins[src[len(pair.ORIGIN):]]=data
    pair.ASSETS={path:(Path(path).name,'text/html' if path==pair.DOC else 'text/css',pair.sha(data)) for path,data in pins.items()}
    flags=['--expand-captured-css-budget'] if url=='https://vercel.com/' else []
    observed,native_png=native(pins,flags)
    reference,ref=pair.chromium(a.chromium.resolve(strict=True),pins)
    # A flat native raster is never a site frame. Permit the known Three demo
    # background to furnish a strict holdout, never counts it as content.
    if url=='https://threejs.org/examples/webgl_geometry_cube.html':
        with Image.open(BytesIO(reference)) as pic:
            expected_black='76ed5c9c326ba62322d464a22d3fcf7b76c7352c6d33badc36ccea7a33325e97'
            assert pair.sha(pic.convert('RGB').tobytes())==expected_black
        if 'rgb_sha256' in observed:
            assert observed['status']=='flat_no_content' and observed['rgb_sha256']==expected_black
    if url=='https://getbootstrap.com/docs/5.3/examples/dashboard/':
        assert ref['png_sha256']==pair.BASELINE_REFERENCE_SHA
    row['linked_replay']=dict(native=observed,chromium=ref,css_response_sha256={pair.ORIGIN+k:pair.sha(v) for k,v in pins.items() if k!=pair.DOC})
    if observed['status']=='rendered_nonblank':
        assert native_png is not None
        with Image.open(BytesIO(reference)) as old,Image.open(BytesIO(native_png)) as new:
            old,new=old.convert('RGB'),new.convert('RGB')
            row['linked_replay']['rgb_difference_pixels']=sum(bool(any(px)) for px in ImageChops.difference(old,new).getdata())
        name=urlsplit(url).hostname
        (a.out/('native-'+name+'.png')).write_bytes(native_png)
        (a.out/('chromium-'+name+'.png')).write_bytes(reference)
    rows.append(row)
assert pair.sha(binary.read_bytes())==original_sha
print(json.dumps(dict(schema=1,scope='Same frozen ten top-level captures, six exact complete authored stylesheet sets. Linked replay scripts are disabled and no image/font Web requests are fulfilled. Nonblank native output only counts content.',
    renderer_sha256=original_sha,chromium_sha256=pair.CHROMIUM_SHA,original_document_manifest_sha256=h.MANIFEST_SHA,
    reference_viewport=list(pair.VIEW),complete_linked_sites=sum('native' in r['linked_replay'] for r in rows),
    nonblank_linked_frames=sum(r['linked_replay'].get('native',{}).get('status')=='rendered_nonblank' for r in rows),
    results=rows),indent=2))
