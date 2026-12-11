import hashlib,json,pathlib,sys,subprocess
from playwright.sync_api import sync_playwright
ch=pathlib.Path(sys.argv[1]); assert hashlib.sha256(ch.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
args={"outline-width":["0","0.001px","0.5px","0.99px","1px","1.9px","2.5px","-1px","calc(2px - 3px)","calc(3px - 2.9px)","0.5em","calc(-1px + 0.5em)","thin","medium","thick","inherit","initial","5%","calc(2px + 0%)"],"outline-offset":["0","0.001px","0.5px","0.99px","1.9px","2.5px","-0.5px","-0.99px","-1.9px","-2.5px","calc(2px - 3px)","calc(3px - 2.9px)","0.5em","thin","inherit","initial","5%","calc(2px + 0%)"]}
with sync_playwright() as p,p.chromium.launch(executable_path=str(ch),chromium_sandbox=True) as b:
 ctx=b.new_context(offline=True)
 page=ctx.new_page();page.set_content('<div id="parent"><div id="target"></div></div>')
 data=page.evaluate('''a=>Object.entries(a).flatMap(([property, items])=>items.flatMap(value=>['none','dotted','auto'].map(style=>{
  parentNode.style='font-size:30px; outline-width:4px; outline-offset:-3px';
  const t=document.querySelector('#target');t.style='font-size:40px';t.style.outlineStyle=style;t.style.setProperty(property, value);
  return {property,value,style,specified:t.style.getPropertyValue(property),supported:CSS.supports(property,value),computed:getComputedStyle(t).getPropertyValue(property)};
 })))'''.replace('parentNode.style','document.querySelector("#parent").style'),args)
if len(sys.argv)>2:
 native=pathlib.Path(sys.argv[2]).resolve()
 for row in data:
  name=row['property']
  setup=[
   dict(selector='#parent', property='font-size', value='30px'),
   dict(selector='#target', property='font-size', value='40px'),
   dict(selector='#target', property='outline-style', value=row['style']),
   dict(selector='#parent', property=name, value='4px' if name=='outline-width' else '-3px'),
  ]
  request=dict(target_parent='parent',target_ancestry=['parent'],setup=setup)
  payload='\0'.join([name,row['value'],json.dumps(request)]).encode()
  answer=json.loads(subprocess.check_output([str(native)],input=payload))
  row['native']=answer
  row['match']=(answer['status']=='valid' and row['computed']==answer['computed']==answer['computed_roundtrip']) if row['supported'] else answer['status']=='invalid'
 assert len(data)==111 and all(row['match'] for row in data)
print(json.dumps(data,indent=2))
