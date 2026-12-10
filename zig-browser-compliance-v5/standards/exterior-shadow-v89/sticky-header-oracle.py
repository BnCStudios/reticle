import argparse,importlib.util,json
from pathlib import Path
p=argparse.ArgumentParser()
for k in ['archive','dashboard-tool','chromium','output']:p.add_argument('--'+k,required=True,type=Path)
a=p.parse_args()
spec=importlib.util.spec_from_file_location('pair',a.dashboard_tool); pair=importlib.util.module_from_spec(spec);spec.loader.exec_module(pair)
pins={route:(a.archive/v[0]).read_bytes() for route,v in pair.ASSETS.items()}
assert all(pair.sha(pins[route])==v[2] for route,v in pair.ASSETS.items())
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
Q=r"""() => {
 const props='display,visibility,position,top,right,bottom,left,overflow,overflow-x,overflow-y,width,min-width,max-width,height,min-height,max-height,flex-direction,flex-wrap,flex-basis,flex-grow,flex-shrink,align-self,align-items,justify-content,row-gap,column-gap,box-shadow,background-color,color,z-index,margin-left,margin-right,margin-top,margin-bottom,padding-left,padding-right,padding-top,padding-bottom,white-space,font-family,font-size,line-height'.split(',');
 const shape=e=>{if(!e)return null; const s=getComputedStyle(e),r=e.getBoundingClientRect(); return {tag:e.localName,classes:e.getAttribute('class'),text:(e.children.length===0?e.textContent.trim():null),rectPx64:[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64)),css:Object.fromEntries(props.map(k=>[k,s.getPropertyValue(k)]))};};
 const hdr=document.querySelector('header.navbar');
 const descendants=[...hdr.querySelectorAll('*')].map(shape);
 const hits=[[20,20],[200,31],[1270,20],[500,50],[215,50]].map(p=>{const e=document.elementFromPoint(...p);return [p,e?{tag:e.localName,classes:e.getAttribute('class')}:null]});
 return {scrollY,viewport:[innerWidth,innerHeight],scrollHeight:document.documentElement.scrollHeight, header:shape(hdr),parent:shape(hdr.parentElement),direct:hdr.parentElement===document.body,after:shape(hdr.nextElementSibling),descendants,hits};
}"""
def observe(page):
 initial=page.evaluate(Q)
 page.evaluate('() => scrollTo(0,80)')
 result=page.evaluate(Q)
 page.evaluate('() => scrollTo(0,99999)')
 end=page.evaluate(Q)
 page.evaluate('() => scrollTo(0,0)')
 assert page.evaluate(Q)==initial
 return dict(initial=initial,scroll80=result,scrollEnd=end)
_,res=pair.chromium(a.chromium.resolve(),pins,observe)
assert res['png_sha256']==pair.BASELINE_REFERENCE_SHA
a.output.write_text(json.dumps(res,indent=2)+'\n')
for k,st in res['observations'].items():
 print(k,st['scrollY'],st['scrollHeight'],st['header']['rectPx64'],st['after']['rectPx64'])
 for n in st['descendants']: print(' ',n['tag'],n['classes'],n['rectPx64'],n['css']['display'],n['css']['position'],n['css']['width'])
