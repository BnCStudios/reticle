import json,pathlib,hashlib,subprocess,sys
from playwright.sync_api import sync_playwright
ch,exe=map(pathlib.Path,sys.argv[1:])
assert hashlib.sha256(ch.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
names=['place-content','align-content','justify-content','place-items','align-items','justify-items','place-self','align-self','justify-self']
def set_(p,v,priority=''):return dict(action='set',property=p,value=v,priority=priority)
def remove(p):return dict(action='remove',property=p)
cases=[
 [set_('place-content','first baseline')],
 [set_('place-content','center end','important'),set_('justify-content','start')],
 [set_('place-content','safe center unsafe end'),set_('place-content','nonsense')],
 [set_('align-content','center'),set_('justify-content','center')],
 [set_('place-items','stretch right legacy')],
 [set_('place-items','inherit','important'),set_('align-items','initial')],
 [set_('place-items','center center'),remove('place-items')],
 [set_('place-self','unsafe self-start stretch')],
 [set_('place-self','first baseline'),remove('justify-self')],
 [set_('place-self','revert-layer'),set_('place-self','auto')],
]
with sync_playwright() as p, p.chromium.launch(executable_path=str(ch),chromium_sandbox=True) as b:
 c=b.new_context(offline=True,service_workers='block'); page=c.new_page()
 reference=page.evaluate('([cases, names])=>cases.map(acts=>{const s=document.createElement("div").style;for(const a of acts) if(a.action==="set")s.setProperty(a.property,a.value,a.priority); else s.removeProperty(a.property); return {values:Object.fromEntries(names.map(k=>[k,[s.getPropertyValue(k),s.getPropertyPriority(k)]])), count:s.length,css:s.cssText}})',[cases,names])
native=[]
for acts in cases:
 vals={}
 for n in names:
  x=json.loads(subprocess.check_output([str(exe)],input=json.dumps(dict(op='declarations',decl_actions=acts,property=n,serialization=True)).encode()))
  assert x['status']=='valid'
  vals[n]=[x['text'],x['priority']]
 native.append(dict(values=vals,count=x['count'],css=x['css_text']))
print(json.dumps([dict(ops=ops,reference=a,native=b,match=a==b) for ops,a,b in zip(cases,reference,native)],indent=2))
