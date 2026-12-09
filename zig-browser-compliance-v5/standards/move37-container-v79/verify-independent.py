#!/usr/bin/env python3
"""Fail-closed independent Move 37 authored snapshot review, no network."""
import argparse, hashlib, io, json, pathlib, subprocess, tempfile
from PIL import Image, ImageChops
from playwright.sync_api import sync_playwright

p=argparse.ArgumentParser()
for f in ('baseline','chromium','candidate'): p.add_argument('--'+f, type=pathlib.Path, required=f!='candidate')
a=p.parse_args()
def digest(b): return hashlib.sha256(b).hexdigest()
assert digest(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
base='body{margin:0;background:white}.pane{display:block;container-type:inline-size;width:130px;background:yellow'
base2='}.target{display:block;width:30px;height:20px;background:red'
after='}.after{display:block;width:120px;height:20px;background:blue}'
markup='<div class=pane><div class=target></div></div><div class=after></div>'
def doc(css,markup=markup): return f'<!doctype html><html><head><style>{css}</style></head><body>{markup}</body></html>'.encode()
def query(q=110,decl='background:green',selector='.target'): return f'@container (min-width:{q}px){{{selector}{{{decl}}}}}'
def page(host='',child='',condition=None,html=markup): return doc(base+host+base2+child+after+(query() if condition is None else condition),html)
def run(bin,body,on=False):
 return subprocess.run([str(bin.resolve()),'snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--viewport','180','140',*(['--container-first-frame'] if on else [])],input=body,capture_output=True,timeout=20)
def outcome(r):
 assert (r.returncode==0)==bool(r.stdout), (r.returncode,r.stdout[:60],r.stderr)
 return {'exit':r.returncode,'stdout_bytes':len(r.stdout),'stderr':r.stderr.decode()}
legacy={k:doc('body{margin:0;background:white}.target{display:block;width:30px;height:20px;background:red;'+v+'}', '<div class=target></div>') for k,v in {
 'ordinary':'','normal':'container-type:normal','initial':'container-type:initial','inherit':'container-type:inherit','important':'container-type:normal!important','variable':'container-type:var(--t);--t:normal','overwritten':'container-type:inline-size;container-type:normal','inline_size':'container-type:inline-size'}.items()}
visual={
 'plain':page(host=';height:60px'),
 'auto_child_margin':page(child=';margin-top:20px'),
 'fixed_child_margin':page(host=';height:40px',child=';margin-top:20px'),
 'guarded_child_margin':page(condition=query(decl='background:green;margin-top:20px')),
 'threshold_110':page(host=';height:60px',condition=query(110)),
 'threshold_140':page(host=';height:60px',condition=query(140)),
 'contained_float_no_margin':page(child=';float:left'),
}
denied={'root':page(condition=query(selector='html')),'container_itself':page(condition=query(selector='.pane')),'outside_and_inside':page(html='<div class=target></div>'+markup)}
report={'baseline_sha256':digest(a.baseline.read_bytes()),'chromium_sha256':digest(a.chromium.read_bytes()),'candidate_sha256':digest(a.candidate.read_bytes()) if a.candidate else None,'legacy':{},'visual':{},'denied':{},'issues':[]}
def problem(label): report['issues'].append(label)
for k,x in legacy.items():
 old=run(a.baseline,x); entry=report['legacy'][k]={'v77':outcome(old),'fixture_sha256':digest(x)}
 assert (old.returncode==0) if k=='ordinary' else (b'UnsupportedProperty' in old.stderr and old.returncode)
 if a.candidate:
  off=run(a.candidate,x); entry['candidate_off']=outcome(off)
  if (off.returncode,off.stdout,off.stderr)!=(old.returncode,old.stdout,old.stderr): problem('opt-out drift: '+k)
if a.candidate:
 x=visual['plain']; old=run(a.baseline,x); off=run(a.candidate,x)
 report['guard_switch_off']={'v77':outcome(old),'candidate':outcome(off)}
 if (off.returncode,off.stdout,off.stderr)!=(old.returncode,old.stdout,old.stderr) or b'UnsupportedAtRule' not in off.stderr: problem('guard switch off')
 for k,x in denied.items():
  r=run(a.candidate,x,True); report['denied'][k]=outcome(r)
  if not r.returncode or r.stdout: problem('exterior matched guard accepted: '+k)
with tempfile.TemporaryDirectory(prefix='move37-review-') as td, sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 context=browser.new_context(viewport={'width':180,'height':140},java_script_enabled=False)
 page=context.new_page()
 slot=[b'']
 page.route('**/*',lambda r:r.fulfill(status=200,body=slot[0],content_type='text/html') if r.request.url=='http://move.test/' else r.abort())
 for k,x in visual.items():
  slot[0]=x
  assert page.goto('http://move.test/').ok
  bounds={s:page.locator('.'+s).bounding_box() for s in ('pane','target','after')}
  ref=Image.open(io.BytesIO(page.screenshot())).convert('RGB')
  row=report['visual'][k]={'fixture_sha256':digest(x),'reference_rgb_sha256':digest(ref.tobytes()),'reference_rect':bounds}
  if not a.candidate: continue
  r=run(a.candidate,x,True); row['native']=outcome(r)
  if not r.stdout:
   # A transactional refusal is acceptable for unsupported layout; retain only
   # the observed gate, and distinguish refused features from actual parity.
   row['disposition']='refused'
   if k in ('plain','threshold_110','threshold_140'): problem('lost known native pass: '+k)
   continue
  out=json.loads(r.stdout); cert=out['certificate']
  row.update(receipt=cert.get('container_frame'),source_sha256=cert['source_sha256'],document_sha256=cert['document_sha256'],expected_raw_stylesheet_sha256=digest(x.split(b'<style>',1)[1].split(b'</style>',1)[0]))
  if k.startswith('threshold_') and row['expected_raw_stylesheet_sha256'] not in (row['source_sha256'],(row['receipt'] or {}).get('stylesheet_sha256')): problem('raw stylesheet fingerprint missing or incorrect: '+k)
  if not row['receipt']: problem('missing container receipt: '+k)
  if row['document_sha256']!=digest(x): problem('incorrect unchanged document SHA: '+k)
  svg=pathlib.Path(td)/'frame.svg'; png=svg.with_suffix('.png')
  svg.write_text(out['svg'])
  subprocess.run(['inkscape',str(svg),'--export-filename='+str(png)],check=True,capture_output=True,timeout=10)
  native=Image.open(png).convert('RGB'); bounds=ImageChops.difference(native,ref).getbbox()
  row.update(disposition='matched' if bounds is None else 'accepted_pixel_mismatch',native_rgb_sha256=digest(native.tobytes()),diff_bounds=bounds)
  if bounds: problem('accepted pixel mismatch: '+k)
 context.close(); browser.close()
if a.candidate:
 low,high=[report['visual'][k] for k in ('threshold_110','threshold_140')]
 if low.get('receipt') and high.get('receipt'):
  if (low['receipt']['applied'],high['receipt']['not_matched'])!=(1,1): problem('opposite thresholds no longer bind to real conditions')
  if low['source_sha256']==high['source_sha256'] and low['receipt'].get('stylesheet_sha256')==high['receipt'].get('stylesheet_sha256'): problem('source fingerprint conflates opposite guard thresholds')
print(json.dumps(report,indent=2,sort_keys=True))
raise SystemExit(bool(report['issues']))
