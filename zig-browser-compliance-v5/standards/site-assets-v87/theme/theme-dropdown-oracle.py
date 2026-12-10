#!/usr/bin/env python3
"""Measure the unchanged Dashboard's fixed theme control using pinned offline Chromium."""
import argparse
import importlib.util
import json
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ('archive','dashboard-tool','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool)
pair=importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)
pins={route:(a.archive/v[0]).read_bytes() for route,v in pair.ASSETS.items()}
assert all(pair.sha(pins[route])==v[2] for route,v in pair.ASSETS.items())
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
query=r"""() => {
  const button=document.querySelector('#bd-theme');
  const host=button.parentElement;
  const icon=button.querySelector('svg.bi');
  const shape=(e,pseudo=null)=>{
    const s=getComputedStyle(e,pseudo), r=e.getBoundingClientRect();
    const rect=[r.x,r.y,r.width,r.height].map(n=>Math.round(n*64));
    const view=r.width>0&&r.height>0&&r.left<innerWidth&&r.top<innerHeight&&r.right>0&&r.bottom>0;
    const all=Object.fromEntries(['display','position','visibility','opacity','z-index','height','width','min-width','max-width',
      'min-height','max-height','margin-inline-start','margin-inline-end','margin-block-start','margin-block-end',
      'padding-inline-start','padding-inline-end','padding-block-start','padding-block-end','border-top-width',
      'border-right-width','border-bottom-width','border-left-width','inset-block-start','inset-block-end',
      'inset-inline-start','inset-inline-end','font-size','line-height','flex-basis','flex-grow','flex-shrink','flex-direction','column-gap',
      'row-gap','align-items','align-self','box-sizing','overflow','clip','fill','stroke','transform',
      'background-color','color','content','vertical-align','border-top-color','border-bottom-color','border-left-color',
      'border-right-color','stroke-width','pointer-events'].map(k=>[k,s.getPropertyValue(k)]));
    return {tag:e.localName, rectPx64:rect, viewportIntersection:view,
      drawCandidate:view&&s.visibility==='visible'&&Number(s.opacity)>0&&s.display!=='none',
      classes:e.getAttribute('class'), clip:s.clip!== 'auto' ? s.clip : null, style:all};
  };
  const hit=(x,y)=>{const e=document.elementFromPoint(x,y);return e ? {tag:e.localName,id:e.id,classes:e.getAttribute('class')} : null;};
  const b=button.getBoundingClientRect(), r=icon.getBoundingClientRect();
  const points=[[b.left+2,b.top+2],[b.left+b.width/2,b.top+b.height/2],[r.left+r.width/2,r.top+r.height/2],[b.right-3,b.top+b.height/2]]
    .map(q=>q.map(v=>Math.round(v*64)/64));
  return {viewport:[innerWidth,innerHeight],rootFont:getComputedStyle(document.documentElement).fontSize,hostIsDirectBody:host.parentElement===document.body,
    host:shape(host),button:shape(button),icon:shape(icon), pseudoAfter:shape(button,'::after'),
    svgViewport:{width:icon.getAttribute('width'),height:icon.getAttribute('height'),viewBox:icon.getAttribute('viewBox'),
                use:icon.querySelector('use').getAttribute('href')},
    descendants:[...host.querySelectorAll('*')].map(e=>shape(e)).filter(e=>e.drawCandidate),
    points:points.map(q=>({point:q,hit:hit(...q)}))};
}"""
_, r = pair.chromium(a.chromium.resolve(),pins,lambda page: page.evaluate(query))
assert r['png_sha256']==pair.BASELINE_REFERENCE_SHA
result=r['observations']
for label,where,prop,value in [('icon_removed','#bd-theme svg.bi','display','none'),
                               ('icon_width_2em','#bd-theme svg.bi','width','2em'),
                               ('fixed_shrink_disabled','#bd-theme','flex-shrink','0')]:
    def observe(page):
        page.evaluate("(x)=>document.querySelector(x[0]).style.setProperty(x[1],x[2],'important')",[where,prop,value])
        altered=page.evaluate(query)
        return {k:altered[k]['rectPx64'] for k in ('host','button','icon')}
    _, altered=pair.chromium(a.chromium.resolve(),pins,observe)
    result[label]=altered['observations']
    result[label]['png_sha256']=altered['png_sha256']
assert result['hostIsDirectBody'] and result['host']['style']['position']=='fixed'
assert result['button']['style']['display']=='flex'
assert result['icon_removed']['button'][2]<result['button']['rectPx64'][2]
assert result['icon_width_2em']['button'][2]>result['button']['rectPx64'][2]
r.update(schema=1,url=pair.ORIGIN+pair.DOC,scope='Unchanged exact archived Dashboard document and pinned stylesheet bodies. Stock Chromium with page scripts disabled. Geometry perturbations are isolated observer diagnostics; no native claim.')
print(json.dumps(r,indent=2))
