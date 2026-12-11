from pathlib import Path
from hashlib import sha256
from playwright.sync_api import sync_playwright
import json,sys
chrome,html,assets=map(Path,sys.argv[1:])
uri='https://tailwindcss.com/docs/installation/using-vite'
pins={
'/_next/static/chunks/017r-ibrf-le-.css':'c4870da5ca1efe37273ba6a706c47825413c72bc2c9c553623f6f7e56027a40e',
'/_next/static/chunks/0n9_1tq74i09x.css':'4381b1c970af2bb270f5e22caab62bb88f1c6fe88af3b7f3d8890afee6e21133'}
def read(path,pin):
    b=path.read_bytes()
    assert sha256(b).hexdigest()==pin
    return b
page_bytes=read(html,'f3e1d6ab781c4edf4d2e375f199f577e4885481cc443ccdb7a40fd30ad117275')
style={key:read(assets/('asset-'+dig),dig) for key,dig in pins.items()}
read(chrome,'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614')
with sync_playwright() as p:
    b=p.chromium.launch(executable_path=str(chrome.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(offline=True,service_workers='block',viewport={'width':1280,'height':800},java_script_enabled=False)
    pg=c.new_page()
    def route(r):
        url=r.request.url
        if url==uri:
            r.fulfill(content_type='text/html',body=page_bytes)
        elif url.startswith('https://tailwindcss.com') and url.removeprefix('https://tailwindcss.com') in style:
            r.fulfill(content_type='text/css',body=style[url.removeprefix('https://tailwindcss.com')])
        else: r.abort()
    pg.route('**/*',route)
    pg.goto(uri)
    m=pg.evaluate("""()=>{
      const btn=[...document.querySelectorAll('button[title="Copy to clipboard"]')].find(b=>b.previousElementSibling?.textContent==='Terminal');
      const head=btn.parentElement, shell=head.parentElement, pre=shell.querySelector('pre'), code=pre.firstElementChild, row=code.firstElementChild;
      const used=e=>{const s=getComputedStyle(e), r=e.getBoundingClientRect();return {width:r.width,height:r.height,x:r.x,y:r.y,lineHeight:s.lineHeight,fontSize:s.fontSize,fontFamily:s.fontFamily,color:s.color,display:s.display,minHeight:s.minHeight}}
      const out=Object.fromEntries(Object.entries({btn,head,shell,pre,code,row}).map(([n,e])=>[n,used(e)]));
      out.shellRelativeButton=[out.btn.x-out.shell.x,out.btn.y-out.shell.y,out.btn.width,out.btn.height];
      return out;
    }""")
    print(json.dumps(m,indent=2))
    b.close()
