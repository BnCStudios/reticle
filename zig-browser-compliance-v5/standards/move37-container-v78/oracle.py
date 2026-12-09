from pathlib import Path
from io import BytesIO
from PIL import Image
import json,hashlib,os
from playwright.sync_api import sync_playwright
D=Path(__file__).parent
fixture=(D/'fixture.html').read_bytes()
expo=lambda b:hashlib.sha256(b).hexdigest()
executable=Path(os.environ['CHROMIUM_BINARY']).resolve()
PIN='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert expo(executable.read_bytes())==PIN
viewport=[1280,800]
plan=[
 ('cold_wide',1,{},True,'inner'),
 ('resize_inner_only',1,{'width':'400px'},False,'inner'),
 ('near_ineligible_falls_back',2,{'containerType':'normal'},True,'outer'),
 ('near_eligible_again',3,{'containerType':'inline-size'},False,'inner'),
 ('resize_to_inclusive_threshold',3,{'width':'440px'},True,'inner'),
 ('resize_one_pixel_below_threshold',3,{'width':'439px'},False,'inner'),
]
records=[]; requests=[]; stale_point=None
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=str(executable),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
 c=b.new_context(offline=True,viewport=dict(width=viewport[0],height=viewport[1]),device_scale_factor=1,color_scheme='light',service_workers='block')
 c.route('**/*',lambda q:(requests.append(q.request.url),q.abort()))
 p=c.new_page(); p.set_content(fixture.decode(),wait_until='load')
 p.evaluate('''()=>{window.clickAudit=[];document.addEventListener('click',e=>window.clickAudit.push({target:e.target.id,x:e.clientX,y:e.clientY,trust:e.isTrusted}),true);}''')
 for seq,(label,topology,mut,inner_active,selected) in enumerate(plan,1):
  if mut:p.evaluate('(fields)=>Object.assign(document.querySelector("#inner").style,fields)',mut)
  r=p.evaluate('''async()=>{
    const ids=['outer','inner'], es=ids.map(x=>document.getElementById(x)), f=document.querySelector('#outer').offsetWidth;
    const content=await new Promise(resolve=>{
      const out={};const o=new ResizeObserver(entries=>{
        for(const row of entries){const s=row.contentBoxSize[0];out[row.target.id]=[s.inlineSize,s.blockSize];}
        if(Object.keys(out).length===2){o.disconnect();resolve(out);}
      });es.forEach(n=>o.observe(n));
    });
    const rect=n=>{const r=n.getBoundingClientRect();return [r.x,r.y,r.width,r.height]};
    const center=(x,y,w,h)=>[Math.floor(x+w/2),Math.floor(y+h/2)];
    const inside=(x,y,w,h)=>[Math.floor(x+w-8),Math.floor(y+8)];
    const subject=n=>{
      const s=getComputedStyle(n),v=rect(n), mid=center(...v), pixel=inside(...v);
      return {rect:v, width:s.width,height:s.height, background:s.backgroundColor,color:s.color,
        branch:s.getPropertyValue('--size-branch').trim(),center:mid,center_hit:document.elementFromPoint(...mid)?.id??null,pixel_sample:pixel};
    };
    const containers=Object.fromEntries(es.map(n=>{
      const s=getComputedStyle(n), q=content[n.id], rr=rect(n);
      return [n.id,{id:n.id,parent:n.parentElement.id||null,content_px:q,content_px64:q.map(x=>Math.round(x*64)),border_rect:rr,name:s.containerName,type:s.containerType,writing_mode:s.writingMode,
        box_sizing:s.boxSizing,padding:[s.paddingTop,s.paddingRight,s.paddingBottom,s.paddingLeft],border:[s.borderTopWidth,s.borderRightWidth,s.borderBottomWidth,s.borderLeftWidth]}];
    }));
    return {viewport:[innerWidth,innerHeight],root_font_px:parseFloat(getComputedStyle(document.documentElement).fontSize),
            containers,subjects:{inner:subject(document.querySelector('#inner-target')),outer:subject(document.querySelector('#outer-target')),follower:subject(document.querySelector('#inner-follow'))}};
  }''')
  assert r['viewport']==viewport and r['root_font_px']==16
  assert r['subjects']['outer']['branch']=='on' and (r['subjects']['inner']['branch']=='on')==inner_active
  if seq==1:
   x,y,_,_=r['subjects']['inner']['rect']
   stale_point=[x+170,y+58]
  chrome_old_hit=p.evaluate('xy=>document.elementFromPoint(...xy)?.id??null',stale_point)
  png=p.screenshot(animations='disabled',caret='hide')
  raw=Image.open(BytesIO(png)).convert('RGB')
  for k,s in r['subjects'].items():
   pixel=raw.getpixel(tuple(s['pixel_sample']))
   css=tuple(int(x) for x in s['background'].removeprefix('rgb(').removesuffix(')').split(', '))
   s['sample_rgb']=pixel
   assert pixel==css and s['center_hit']=={'inner':'inner-target','outer':'outer-target','follower':'inner-follow'}[k],(k,s)
  r['pixels']={'viewport_rgb_sha256':expo(raw.tobytes()),'viewport_png_sha256':expo(png),
               'stale_point_rgb':raw.getpixel(tuple(stale_point))}
  if seq in (1,2,3):
   (D/f'{seq:02d}-{label}.png').write_bytes(png)
  def actual_click(point):
   p.mouse.click(*point)
   events=p.evaluate('()=>window.clickAudit.splice(0)')
   assert len(events)==1 and events[0]['trust'] is True
   return events[0]
  clicks={}
  for k in ('inner','outer'):
   target=r['subjects'][k]
   clicks[k]=actual_click(target['center'])
   assert clicks[k]['target']==target['center_hit']
  clicks['old_point_as_fresh_browser_input']=actual_click(stale_point)
  assert clicks['old_point_as_fresh_browser_input']['target']==chrome_old_hit
  # This expected guard is the client-side oracle contract, not an assertion
  # that stock Chromium knows Zig revision IDs. A stale id never dispatches.
  supplied=1
  stale={'provided_revision':supplied,'committed_revision':seq,'accepted':supplied==seq,'chrome_click_dispatched':False}
  if stale['accepted']:
   stale['click']=actual_click(stale_point);stale['chrome_click_dispatched']=True
  else:
   assert not p.evaluate('()=>window.clickAudit.splice(0)')
  r.update(id=seq,topology_generation=topology,mutation=mut,label=label,selected={'inner':selected,'outer':'outer'},
           pair_truth={'inner/route-min-400':inner_active,'outer/route-min-400':True},
           stable_probe=stale_point,old_probe_hit=chrome_old_hit,actual_chromium_clicks=clicks,revision_guard_control=stale)
  records.append(r)
 b.close()
assert records[0]['old_probe_hit']=='inner-target'
assert records[1]['old_probe_hit']=='inner-follow'
assert records[2]['old_probe_hit']=='inner-target'
assert [a['containers']['inner']['content_px'][0] for a in records]==[470,360,360,360,400,399]
assert len({tuple(a['containers']['outer']['content_px']) for a in records})==1
assert all(a['subjects']['outer']==records[0]['subjects']['outer'] for a in records)
assert not requests
assert [r['revision_guard_control']['chrome_click_dispatched'] for r in records]==[True]+[False]*5
out={'chromium_sha256':PIN,'fixture_sha256':expo(fixture),'viewport':viewport,'root_font_px':16,
     'query':{'id':'route-min-400','prelude':'route (min-width: 400px)','order':0,'targets':['outer','inner']},
     'topology_policy':'container eligibility changes begin a new topology generation; only size changes are incremental revisions',
     'revision_guard_note':'Authored client guard, not native Chromium behavior. Without it, a valid new physical click at the old coordinate hits the indicated current element.',
     'zero_resource_attempts':not requests,'revisions':records}
(D/'oracle.json').write_text(json.dumps(out,indent=2)+'\n')
for a in records:print(a['id'],a['topology_generation'],a['label'],a['containers']['inner']['content_px'],a['subjects']['inner']['rect'],a['old_probe_hit'],a['revision_guard_control']['accepted'])
