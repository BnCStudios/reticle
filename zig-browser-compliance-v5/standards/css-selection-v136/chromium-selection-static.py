import hashlib,json,sys
from pathlib import Path
from playwright.sync_api import sync_playwright
c,proof=map(Path,sys.argv[1:3]); pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
def sha(b):return hashlib.sha256(b).hexdigest()
assert sha(c.read_bytes())==pin
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(c),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 ctx=b.new_context(viewport={'width':420,'height':100},offline=True,java_script_enabled=False,service_workers='block')
 ctx.route('**/*',lambda r:r.abort()); page=ctx.new_page(); result={}
 for rule in ('-moz-user-select:none','-webkit-user-select:none','user-select:none','user-select:text',''):
  page.set_content(f'<!doctype html><p id=txt style="{rule}">Selection witness.</p>')
  details=page.evaluate('''()=>{
    let n=document.querySelector('p'), v=getComputedStyle(n), s=getSelection(), r=document.createRange();
    let supported=['-moz-user-select','-webkit-user-select','user-select'].map(k=>CSS.supports(k,'none'));
    s.removeAllRanges();r.selectNodeContents(n);s.addRange(r);
    return {supported,computed:v.userSelect,moz:v.getPropertyValue('-moz-user-select'),alias:v.getPropertyValue('-webkit-user-select'),selected:String(s),ranges:s.rangeCount};
  }''')
  result[rule]=details
  print(rule,details,flush=True)
 b.close()
assert result['-moz-user-select:none']==result[''] and result['-moz-user-select:none']['supported']==[False,True,True]
assert result['-webkit-user-select:none']==result['user-select:none'] and result['user-select:none']['computed']=='none'
assert result['user-select:text']['computed']=='text' and result['user-select:text']['selected']=='Selection witness.'
proof.write_text(json.dumps({'chromium_sha256':pin,'controls':result,
 'scope':'Explicit authored computed aliases and existing DOM range, not native user input or page parity.'},indent=2)+'\n')
