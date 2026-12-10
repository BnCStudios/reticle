from pathlib import Path
from io import BytesIO
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
import argparse,hashlib,json,subprocess
parser = argparse.ArgumentParser()
parser.add_argument('--baseline', type=Path, required=True)
parser.add_argument('--candidate', type=Path, required=True)
parser.add_argument('--chromium', type=Path, required=True)
parser.add_argument('--out', type=Path, required=True)
args = parser.parse_args()
d = args.out.resolve()
d.mkdir(parents=True, exist_ok=True)
sha=lambda x:hashlib.sha256(x).hexdigest()
chrome=args.chromium.resolve()
assert sha(chrome.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
exe=args.candidate.resolve(); old=args.baseline.resolve()
base=['snapshot','--certify-static','--fixed-first-frame','--standards-body-flow']
def run(target,doc,width=180,on=True):
 return subprocess.run([str(target),*base,*(['--container-first-frame'] if on else []),'--viewport',str(width),'100'],input=doc,capture_output=True,timeout=15)
def pane(width=145,border=True,kind='inline-size'):
 return f'.pane{{display:block;container-type:{kind};width:{width}px;height:60px;padding:0 12px;border:3px solid black;box-sizing:{"border-box" if border else "content-box"};background:yellow;}}'
barepane='.pane{display:block;container-type:inline-size;width:130px;background:yellow;}'
afters='.after{display:block;width:120px;height:20px;background:blue;}'
margin_tag='<div class=pane><div class=target></div></div><div class=after></div>'
floor='.target{display:block;width:30px;height:20px;background:red;}'
on='.target{width:55px;background:#008000;}'
onimp='.target{width:55px!important;background:#008000!important;}'
lateimp='.target{width:41px!important;background:blue!important;}'
wrap=lambda text,q: '@container '+q+'{'+text+'}'
def fixture(css,tag=None,body='',root='',second=None):
 tag=tag or '<div class="pane"><div class="target"></div></div>'
 extra=f'<style>{second}</style>' if second else ''
 return f'<!doctype html><html><head><style>{root}body{{margin:0;background:white;{body}}}{css}</style>{extra}</head><body>{tag}</body></html>'.encode()
def check(css,tag=None,**kw): return fixture(pane()+css,tag,**kw)
q110=wrap(on,'(min-width:110px)')
layered='@layer a,b;@layer a{'+floor+'@media (min-width:170px){'+wrap(onimp,'(min-width:110px)')+'}'+wrap(onimp,'(min-width:140px)')+'}@layer b{'+lateimp+'}'
positive={
 'border_box_not_content':(fixture(pane(130)+floor+q110),180,100,0,1),
 'above_threshold':(check(floor+q110),180,115,1,0),
 'equal_threshold':(fixture(pane(110,False)+floor+q110),180,110,1,0),
 'ordinary_later_winner':(check(floor+q110+'.target{width:41px;background:blue;}'),180,115,1,0),
 'actual_body_basis':(fixture(pane(125)+floor+wrap(on,'(min-width:100px)'),body='width:150px;'),180,95,0,1),
 'actual_root_rem':(check(floor+wrap(on,'(min-width:5rem)'),root='html{font-size:24px;}'),180,115,0,1),
 'repeated_layer_media_wide':(check(layered),180,115,1,1),
 'repeated_layer_media_narrow':(check(layered),160,115,0,1),
 'all_guards_cut_by_media':(check(floor+'@media (min-width:200px){'+q110+'}'),180,115,0,0),
 'bfc_auto_child_margin':(fixture(barepane+floor+'.target{margin-top:20px;}'+afters+q110,margin_tag),180,130,1,0),
 'bfc_fixed_child_margin':(fixture(barepane+'.pane{height:40px;}'+floor+'.target{margin-top:20px;}'+afters+q110,margin_tag),180,130,1,0),
 'bfc_guarded_child_margin':(fixture(barepane+floor+afters+wrap('.target{margin-top:20px;background:green;}','(min-width:110px)'),margin_tag),180,130,1,0),
 'bfc_nested_descendant_margin':(fixture(barepane+'.mid{display:block;width:90px;}'+floor+'.target{margin-top:20px;}'+afters+q110,'<div class=pane><div class=mid><div class=target></div></div></div><div class=after></div>'),180,130,1,0),
 'opposite_guard_provenance':(check(floor+wrap(on,'(min-width:140px)')),180,115,0,1),
 'previous_multiple_hosts_now_verified':(check(floor+q110,'<div class=pane><div class=target></div></div><div class=pane></div>'),180,115,1,0),
 'previous_inner_media_now_verified':(check(floor+wrap('@media (min-width:1px){'+on+'}','(min-width:110px)')),180,115,1,0),
}
negative={
 'no_ancestor':check(floor+q110,'<div class=target></div><div class=pane></div>'),
 'block_axis':check(floor+wrap(on,'(min-height:20px)')),
 'no_host_type':fixture(pane(kind='normal')+floor+q110),
 'nested_host':check(floor+q110,'<div><div class=pane><div class=target></div></div></div>'),
 'hidden_host':check(floor+q110,'<div class=pane hidden><div class=target></div></div>'),
 'oversize_body':fixture(pane(179)+floor+q110,body='width:150px;'),
 'named_host':check(floor+wrap(on,'missing (min-width:110px)')),
 'dependent_width':fixture(pane().replace('width:145px','width:80%')+floor+q110),
 'inline_style':check(floor+q110,'<div class=pane style="padding:0"><div class=target></div></div>'),
 'second_stylesheet':check(floor+q110,second='p{margin:0}'),
 'unproven_empty_outer_strut':fixture(barepane+'.pane{margin-top:12px;margin-bottom:16px;}'+floor+afters+q110,'<div class=pane></div><div class=after></div>'),
 'unproved_float':fixture(barepane+floor+'.target{float:left;}'+afters+q110,margin_tag),
}
summary=dict(chromium_sha256=sha(chrome.read_bytes()),native_sha256=sha(exe.read_bytes()),baseline_sha256=sha(old.read_bytes()),positive={},negative={})
with sync_playwright() as pw:
 b=pw.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 for k,(doc,w,content,yes,no) in positive.items():
  c=b.new_context(viewport={'width':w,'height':100},java_script_enabled=False)
  p=c.new_page();p.route('**/*',lambda r:r.fulfill(status=200,body=doc,content_type='text/html') if r.request.url=='http://move.test/' else r.abort())
  assert p.goto('http://move.test/').ok
  actual=p.evaluate("""()=>{
    const host=document.querySelector('.pane'),child=document.querySelector('.target'),sib=document.querySelector('.after');
    const hs=getComputedStyle(host),ts=getComputedStyle(child),r=host.getBoundingClientRect();
    return {content:r.width-parseFloat(hs.paddingLeft)-parseFloat(hs.paddingRight)-parseFloat(hs.borderLeftWidth)-parseFloat(hs.borderRightWidth),hostY:r.y,hostHeight:r.height,childY:child.getBoundingClientRect().y,childWidth:child.getBoundingClientRect().width,childColor:ts.backgroundColor,siblingY:sib?.getBoundingClientRect().y};
  }""")
  np=run(exe,doc,w); assert np.returncode==0,(k,np.returncode,np.stderr)
  j=json.loads(np.stdout); cert=j['certificate']['container_frame']; raw_css=doc.split(b'<style>',1)[1].split(b'</style>',1)[0]
  assert j['certificate']['source_sha256']==sha(raw_css) and len(cert['compiler_sha256'])==64,(k,j['certificate'])
  assert j['generation']==1 and cert['generation']==1 and cert['used_inline_px64']==actual['content']*64==content*64,(k,actual,cert)
  assert (cert['applied'],cert['not_matched'])==(yes,no),(k,cert)
  svg=d/(k+'.svg');png=d/(k+'.png');svg.write_text(j['svg'])
  subprocess.run(['inkscape',str(svg),'--export-filename='+str(png)],check=True,capture_output=True)
  native=Image.open(png).convert('RGB');ref=Image.open(BytesIO(p.screenshot())).convert('RGB')
  assert native.tobytes()==ref.tobytes(),(k,ImageChops.difference(native,ref).getbbox(),actual,cert)
  if k.startswith('bfc_'): assert (actual['hostY'],actual['hostHeight'],actual['childY'],actual['siblingY'])==(0,40,20,40),(k,actual)
  summary['positive'][k]=dict(original_html_sha256=sha(doc),original_sheet_sha256=sha(raw_css),rgb_sha256=sha(native.tobytes()),chromium=actual,receipt=cert)
  c.close()
 b.close()
for k,doc in negative.items():
 n=run(exe,doc)
 assert n.returncode and not n.stdout,(k,n.returncode,n.stderr)
 summary['negative'][k]=dict(exit=n.returncode,stderr=n.stderr.decode(),stdout=len(n.stdout))
for name,target in [('v77_default_raw',old),('candidate_opt_out_raw',exe)]:
 n=run(target,positive['above_threshold'][0],on=False)
 assert n.returncode and not n.stdout and b'UnsupportedAtRule' in n.stderr
 summary['negative'][name]=dict(exit=n.returncode,stderr=n.stderr.decode(),stdout=0)
for value in ['inline-size','normal','initial','inherit','normal!important','var(--mode,normal)','inline-size;container-type:normal']:
 doc=fixture(pane().replace('container-type:inline-size',f'container-type:{value}')+floor)
 prior,next_=run(old,doc,on=False),run(exe,doc,on=False)
 assert prior.returncode==next_.returncode and prior.stderr==next_.stderr and not prior.stdout and not next_.stdout,(value,prior.stderr,next_.stderr)
 assert b'normalized rule 2' in next_.stderr and b'UnsupportedProperty' in next_.stderr
 summary['negative']['legacy_container_type_'+value]=dict(exit=next_.returncode,stderr=next_.stderr.decode(),stdout=0)
t=summary['positive']['above_threshold']; f=summary['positive']['opposite_guard_provenance']
assert t['original_sheet_sha256']!=f['original_sheet_sha256'] and t['receipt']['compiler_sha256']==f['receipt']['compiler_sha256']
print(json.dumps(summary,indent=2))
