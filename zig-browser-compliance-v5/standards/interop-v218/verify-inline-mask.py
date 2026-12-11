"""Integral SVG inline CSS CLI against same-input Chromium."""
import hashlib, importlib.util, json, os, subprocess, sys, tempfile
from pathlib import Path
from PIL import Image
p=Path(__file__).parent
spec=importlib.util.spec_from_file_location('pair', sys.argv[1]);pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
browser,native=map(lambda x:Path(x).resolve(),sys.argv[2:4])
assert pair.sha(browser.read_bytes())==pair.CHROMIUM_SHA
def runner(assets,root,view,expanded,linked=False):
    pair.ORIGIN=root;pair.DOC='/';pair.VIEW=view
    pair.ASSETS={k:(Path(k).name,'text/html' if k=='/' else 'text/css',pair.sha(d)) for k,d in assets.items()}
    opts=['--certify-static','--fixed-first-frame','--standards-body-flow','--viewport',*map(str,view),'--document-path','/','--capture-origin',root,
          ]
    if linked:opts+=['--linked-container-first-frame']
    if expanded:opts+=['--expand-captured-css-budget']
    for k in assets:
        if k!='/':opts+=['--capture-sheet',k]
    with pair.loopback(assets) as (port,seen), tempfile.TemporaryDirectory() as td:
        r=subprocess.run([str(native),str(port),*opts],stdout=subprocess.PIPE,stderr=subprocess.PIPE,stdin=subprocess.DEVNULL,cwd=td,timeout=180)
        m=dict(exit=r.returncode,stdout_bytes=len(r.stdout),stderr=r.stderr.decode(),requests=list(seen))
        assert sorted(assets)==sorted(seen)
        if not r.returncode:
            doc=json.loads(r.stdout);m['certificate']=doc.get('certificate');m['root']=list(doc)
            svg,png=Path(td)/'a.svg',Path(td)/'a.png';svg.write_text(doc['svg'])
            subprocess.run(['inkscape',str(svg),'--batch-process','--export-area-page','--export-type=png',f'--export-filename={png}'],check=True,capture_output=True)
            pixels=Image.open(png).convert('RGB')
            m['rgb_sha256']=pair.sha(pixels.tobytes())
            assert 'native-integral-svg-mask' in doc['svg']
        else:
            assert not r.stdout
    ref,proof=pair.chromium(browser,assets)
    from io import BytesIO
    ref=Image.open(BytesIO(ref)).convert('RGB')
    proof['rgb_sha256']=pair.sha(ref.tobytes())
    if not r.returncode:
        m['exact_rgb']=m['rgb_sha256']==proof['rgb_sha256']
        diff = [max(abs(a-b) for a,b in zip(i,j)) for i,j in zip(pixels.getdata(),ref.getdata())]
        m['different_pixels']=sum(v!=0 for v in diff);m['largest_channel_delta']=max(diff)
    return {'native':m,'chromium':proof,'assets':{k:pair.sha(v) for k,v in assets.items()}}
cases=json.loads(Path('fixtures/index.json').read_text())
records={}
for key,expected in cases.items():
 html=Path('fixtures',key+'.html').read_bytes()
 observed=runner({'/':html},'https://inline-mask-css.test',(96,68),False)
 n=observed['native']
 if expected is not None:
  assert n['exit']==0 and n.get('exact_rgb'),(key,n)
 else:
  assert n['exit'] and not n['stdout_bytes'],(key,n)
 records[key]=observed
assert records['pure_luminance']['native']['rgb_sha256']!=records['pure_alpha']['native']['rgb_sha256']
print(json.dumps(records,indent=2))
