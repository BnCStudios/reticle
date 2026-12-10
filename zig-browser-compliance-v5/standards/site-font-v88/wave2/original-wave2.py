#!/usr/bin/env python3
"""Replay the exact archived homepage with authenticated host font files; no edits."""
import argparse, hashlib, importlib.util, json, os, subprocess, tempfile
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for name in ('renderer','original','css-index','css-assets','font-index','sfnt-index','font-assets','pair'):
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
flags=[]; used=[]
for prefix,family,weight in faces:
 rf,=[f for f in fonts if f['name'].removeprefix('font-').startswith(prefix)]
 sf,=[f for f in sfnts if f['url']==rf['url']]
 path=urlsplit(rf['url']).path
 source=(a.font_assets/rf['name']).resolve(strict=True); prepared=(a.font_assets/'sfnt'/sf['sfnt_name']).resolve(strict=True)
 assert pair.sha(source.read_bytes())==rf['sha256'] and pair.sha(prepared.read_bytes())==sf['sfnt_sha256']
 flags+=['--capture-font-face-italic' if 'Italic.' in prefix else '--capture-font-face',family,str(weight),path,rf['sha256'],sf['sfnt_sha256'],str(source),str(prepared)]
 used.append(dict(url=rf['url'],family=family,weight=weight,style='italic' if 'Italic.' in prefix else 'normal',original_sha256=rf['sha256'],decoded_sha256=sf['sfnt_sha256']))
def run(extras):
 core=['--capture-origin',origin,'--document-path',doc,'--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','1280','800']
 for route in list(routes)[1:]:core+=['--capture-sheet',route]
 with pair.loopback(routes) as (port,seen), tempfile.TemporaryDirectory(prefix='auth-font-site-') as home:
  result=subprocess.run([str(a.renderer.resolve()),str(port),*core,*extras],capture_output=True,timeout=30,
                        env={'HOME':home,'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8'})
  assert seen==list(routes)
  assert result.returncode==1 and not result.stdout
  return dict(exit=result.returncode,stdout_bytes=len(result.stdout),stderr=result.stderr.decode(),requests=list(seen))
baseline=run([])
without_attestation=run(flags)
assert 'enrolled: 2 of 8' in without_attestation['stderr']
proof=['--capture-unavailable-local-font','Helvetica Neue','622a3a201e5fb9d3e2863e9968bcda82c4665315b68650358e3925c9ef0bc117']
candidate=run(flags+proof)
assert 'UnsupportedAtRule' in baseline['stderr']
assert 'CSS capture fonts enrolled: 8 of 8' in candidate['stderr'],candidate
assert 'CSS known unavailable local aliases recorded: 2' in candidate['stderr'],candidate
print(json.dumps(dict(schema=1,scope='Historical HTML and all five stylesheet route bodies unchanged, font assets host-pinned from their exact URLs. Scripts not executed. No frame or parity claim.',
                      url=url,renderer_sha256=pair.sha(a.renderer.read_bytes()),resources={origin+k:pair.sha(v) for k,v in routes.items()},pinned_font_assets=used,baseline=baseline,without_local_attestation=without_attestation,candidate=candidate,
                      local_reference_evidence_sha256=proof[-1]),indent=2))
