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
      const pres=[...document.querySelectorAll('pre.shiki')].filter(e=>[...e.firstElementChild.children].some(l=>l.classList.contains('border-sky-400')));
      const r=(e, owner)=>{const a=e.getBoundingClientRect(),b=owner.getBoundingClientRect();return [a.x-b.x,a.y-b.y,a.width,a.height];};
      const panes=pres.map(pre=>{
        const shell=pre.parentElement.parentElement, code=pre.firstElementChild;
        const rows=[...code.children].filter(e=>e.classList.contains('border-sky-400')).map(row=>{
          const cs=getComputedStyle(row);
          const deviceBg=CSS.supports('background-color',cs.backgroundColor);
          const deviceBorder=CSS.supports('border-left-color',cs.borderLeftColor);
          return {ordinal:[...code.children].indexOf(row), text:row.textContent, rect:r(row,shell), clip:r(pre,shell),
            background:cs.backgroundColor, leftBorderColor:cs.borderLeftColor, borderLeftWidth:cs.borderLeftWidth,
            paddingLeft:cs.paddingLeft,paddingRight:cs.paddingRight,marginLeft:cs.marginLeft,marginRight:cs.marginRight,
            leading:cs.lineHeight, minHeight:cs.minHeight, isolation:cs.isolation, deviceBg,deviceBorder};
        });
        return {title:shell.firstElementChild.firstElementChild.textContent, rows, naturalHeight:shell.getBoundingClientRect().height,
          scrollWidth:pre.scrollWidth, portRect:r(pre,shell), codeRect:r(code,shell), sourceLineCount:code.children.length};
      });
      return {stylesheets:[...document.styleSheets].length, panes};
    }""")
    if m['stylesheets']!=2 or sorted(x['title'] for x in m['panes'])!=['HTML','vite.config.ts']:
        raise SystemExit('Unexpected exact archive or highlighted-source roster')
    print(json.dumps(m,indent=2))
    b.close()
