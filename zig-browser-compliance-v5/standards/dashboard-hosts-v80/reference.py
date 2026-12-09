from pathlib import Path
import argparse, hashlib,json
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
D=Path(__file__).parent
SHA='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
DOC='/docs/5.3/examples/dashboard/'
BASE='https://getbootstrap.com'
ROUTES={
DOC:('new-dashboard.html','text/html; charset=UTF-8','d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c'),
'/docs/5.3/dist/css/bootstrap.min.css':('bootstrap.min.css','text/css; charset=UTF-8','9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d'),
DOC+'dashboard.css':('dashboard.css','text/css; charset=UTF-8','36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d')}
sha=lambda b:hashlib.sha256(b).hexdigest()

def shadow_parts(context,page):
 cdp=context.new_cdp_session(page)
 doc=cdp.send('DOM.getDocument',{'depth':-1,'pierce':True})['root']
 matches={}
 def walk(node, scope=None):
  attrs=dict(zip(node.get('attributes',[])[::2],node.get('attributes',[])[1::2]))
  if node.get('nodeName')=='INPUT':
   scope=attrs.get('id',attrs.get('placeholder',f'input-{len(matches)}')); matches[scope]=[]
  if scope is not None:
   n=attrs.get('pseudo') or node.get('pseudoIdentifier')
   if n and n not in matches[scope]:matches[scope].append(n)
   if attrs.get('id')=='spin' and '-webkit-inner-spin-button' not in matches[scope]:matches[scope].append('-webkit-inner-spin-button')
  for x in node.get('children',[])+node.get('shadowRoots',[])+node.get('pseudoElements',[]): walk(x,scope)
 walk(doc)
 return matches

def main():
 a=argparse.ArgumentParser();a.add_argument('--chromium',type=Path,required=True);a.add_argument('--archive',type=Path,required=True);p=a.parse_args()
 exe=p.chromium.resolve();assert sha(exe.read_bytes())==SHA
 data={url:(p.archive/name).read_bytes() for url,(name,_,_) in ROUTES.items()}
 assert all(sha(data[url])==ROUTES[url][2] for url in data)
 outcomes={}
 with sync_playwright() as w:
  b=w.chromium.launch(executable_path=str(exe),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
  types=('text','search','tel','url','email','password','hidden','number','range','date','month','week','time','datetime-local')
  ctx=b.new_context(offline=True,java_script_enabled=False,service_workers='block')
  ctx.route('**/*',lambda r:r.abort())
  page=ctx.new_page();page.set_content('<!doctype html><style>[type=search]{-webkit-appearance:textfield;outline-offset:-2px}</style>'+''.join(f'<input type={t} id={t}>' for t in types)+'<input id=upper type=SEARCH><div id=noninput type=search></div>')
  outcomes['authored_search']=page.evaluate('''()=>Object.fromEntries(['search','text','upper','noninput'].map(id=>{const e=document.getElementById(id),s=getComputedStyle(e);return [id,{matches:e.matches('[type=search]'),outline:s.outlineOffset,appearance:s.appearance}]}))''')
  assert outcomes['authored_search']['search']=={'matches':True,'outline':'-2px','appearance':'textfield'}
  assert outcomes['authored_search']['text']['matches'] is False and outcomes['authored_search']['text']['outline']=='0px'
  assert outcomes['authored_search']['upper']['matches'] and outcomes['authored_search']['noninput']['matches']
  outcomes['authored_shadow_parts']=shadow_parts(ctx,page)
  assert '-webkit-inner-spin-button' in outcomes['authored_shadow_parts']['number']
  assert all('-webkit-inner-spin-button' not in outcomes['authored_shadow_parts'][t] for t in types[:7])
  page.set_content("""<!doctype html><style>[type=search]::-webkit-search-cancel-button{cursor:pointer;filter:grayscale(1)}</style><input type=search id=live value=word><input type=text id=plain value=word>""")
  cdp=ctx.new_cdp_session(page)
  cdp.send('DOM.enable');cdp.send('CSS.enable')
  nodes=cdp.send('DOM.getDocument',{'depth':-1,'pierce':True})['root']
  stops={}
  def find_spin(node, owner=None):
   attrs=dict(zip(node.get('attributes',[])[::2],node.get('attributes',[])[1::2]))
   if node.get('nodeName')=='INPUT':owner=attrs.get('id')
   if attrs.get('pseudo')=='-webkit-search-cancel-button':
    style=cdp.send('CSS.getComputedStyleForNode',{'nodeId':node['nodeId']})['computedStyle']
    stops[owner]={e['name']:e['value'] for e in style if e['name'] in ('cursor','filter','visibility','display')}
   for n in node.get('children',[])+node.get('shadowRoots',[]):find_spin(n,owner)
  find_spin(nodes)
  outcomes['authored_cancel']=stops
  assert list(stops)==['live'] and stops['live']['cursor']=='pointer' and stops['live']['filter']=='grayscale(1)',stops
  ctx.close()
  seen=[]
  def route(x):
   u=urlsplit(x.request.url)
   if u.scheme=='https' and u.netloc=='getbootstrap.com' and not u.query and u.path in data:
    seen.append(['served',u.path]);x.fulfill(status=200,content_type=ROUTES[u.path][1],body=data[u.path])
   else:seen.append(['blocked',x.request.url]);x.abort()
  ctx=b.new_context(offline=True,viewport={'width':1280,'height':800},device_scale_factor=1,java_script_enabled=False,color_scheme='light',service_workers='block')
  ctx.route('**/*',route)
  page=ctx.new_page();assert page.goto(BASE+DOC,wait_until='load').ok
  inventory=page.evaluate('''()=>{
   const getInputs=()=>[...document.querySelectorAll('input')].map(e=>({raw:e.getAttribute('type'),effective:e.type,parent:e.parentElement.localName,outer:e.outerHTML}));
   let found=[];
   for(const sheet of document.styleSheets){
     function visit(rules){for(const r of rules){if(r.selectorText?.includes('::-webkit-inner-spin-button'))found.push({rule:r.cssText,sheet:sheet.href});if(r.cssRules)visit(r.cssRules);}}
     visit(sheet.cssRules);
   }
   return {inputs:getInputs(),spinRules:found,searchMatches:[...document.querySelectorAll('[type=search]')].length,searchRules:[...document.styleSheets].flatMap(s=>[...s.cssRules].filter(r=>r.selectorText?.replaceAll(String.fromCharCode(34),'').startsWith('[type=search]')).map(r=>r.cssText))};
  }''')
  inventory['original_shadow_parts']=shadow_parts(ctx,page)
  inventory['requests']=seen
  assert [x['effective'] for x in inventory['inputs']]==['text'] and len(inventory['original_shadow_parts'])==1
  assert all('-webkit-inner-spin-button' not in ps for ps in inventory['original_shadow_parts'].values())
  assert inventory['searchMatches']==0 and any('search-cancel-button' in r and 'filter: grayscale(1)' in r for r in inventory['searchRules'])
  assert {v for st,v in seen if st=='served'}==set(data)
  outcomes['dashboard']=inventory
  b.close()
 outcomes['chrome_sha256']=SHA;outcomes['asset_sha256']={k:sha(v) for k,v in data.items()}
 (D/'reference.json').write_text(json.dumps(outcomes,indent=2)+'\n')
 print(outcomes['authored_shadow_parts']); print(inventory)
if __name__=='__main__':main()
