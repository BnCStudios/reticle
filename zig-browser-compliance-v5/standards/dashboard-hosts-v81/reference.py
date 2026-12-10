import json,hashlib,sys
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
sha=lambda x:hashlib.sha256(x).hexdigest()
archive,exe=map(lambda p:Path(p).resolve(),sys.argv[1:])
assert sha(exe.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
D='/docs/5.3/examples/dashboard/'
routes={
D:('new-dashboard.html','text/html','d0f3d7e204a3a539d5308a241d258c07d57b0ed289256682719683dd51de8e6c'),
'/docs/5.3/dist/css/bootstrap.min.css':('bootstrap.min.css','text/css','9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d'),
D+'dashboard.css':('dashboard.css','text/css','36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d')}
data={url:(archive/f).read_bytes() for url,(f,_,_) in routes.items()}
assert all(sha(data[url])==h for url,(_,_,h) in routes.items())
def shadow(c,p):
 dev=c.new_cdp_session(p);dev.send('DOM.enable');dev.send('CSS.enable')
 root=dev.send('DOM.getDocument',{'depth':-1,'pierce':True})['root'];out={}
 def walk(n,kind=None):
  attrs=dict(zip(n.get('attributes',[])[::2],n.get('attributes',[])[1::2]))
  if n.get('nodeName')=='INPUT' and kind is None:
   kind=attrs.get('id',attrs.get('placeholder','unnamed'));out.setdefault(kind,{})
  part=attrs.get('pseudo') or n.get('pseudoIdentifier')
  if kind is not None and part:
   out[kind][part]={s['name']:s['value'] for s in dev.send('CSS.getComputedStyleForNode',{'nodeId':n['nodeId']})['computedStyle'] if s['name']=='background-color'}
  for k in ('children','shadowRoots','pseudoElements'):
   for node in n.get(k,[]):walk(node,kind)
 walk(root)
 return out
out={'chromium_sha256':sha(exe.read_bytes()),'original_sha256':{u:sha(v) for u,v in data.items()}}
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=str(exe),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
 c=b.new_context(offline=True,java_script_enabled=False,service_workers='block',viewport={'width':1280,'height':800})
 seen=[]
 def route(x):
  u=urlsplit(x.request.url)
  if u.scheme=='https' and u.netloc=='getbootstrap.com' and not u.query and u.path in data:
   seen.append(u.path);x.fulfill(status=200,content_type=routes[u.path][1],body=data[u.path])
  else:x.abort()
 c.route('**/*',route)
 p=c.new_page(); assert p.goto('https://getbootstrap.com'+D,wait_until='load').ok
 out['original_types']=p.evaluate('()=>[...document.querySelectorAll("input")].map(e=>e.type)')
 out['original_parts']=shadow(c,p);out['original_requests']=seen
 assert out['original_types']==['text'] and set(seen)==set(data)
 p=c.new_page()
 p.set_content('<!doctype html><style>::-webkit-color-swatch-wrapper{background-color:rgb(241,83,67)}::-webkit-file-upload-button{background-color:rgb(8,43,65)}::file-selector-button{background-color:rgb(47,132,221)}</style><input type=color id=color><input type=file id=file><input type=text id=text><input type=search id=search value=synthetic>')
 out['positive_parts']=shadow(c,p)
 assert out['positive_parts']['color']['-webkit-color-swatch-wrapper']['background-color']=='rgb(241, 83, 67)'
 assert out['positive_parts']['file']['-webkit-file-upload-button']['background-color']=='rgb(47, 132, 221)'
 assert '-webkit-color-swatch-wrapper' not in out['positive_parts']['text'] and '-webkit-file-upload-button' not in out['positive_parts']['text']
 # Alternate author order confirms the vendor alias reaches the same live file part.
 p.set_content('<!doctype html><style>::file-selector-button{background-color:rgb(47,132,221)}::-webkit-file-upload-button{background-color:rgb(8,43,65)}</style><input type=file id=file>')
 out['vendor_last_parts']=shadow(c,p)
 assert out['vendor_last_parts']['file']['-webkit-file-upload-button']['background-color']=='rgb(8, 43, 65)'
 print(json.dumps(out,indent=2))
 b.close()
