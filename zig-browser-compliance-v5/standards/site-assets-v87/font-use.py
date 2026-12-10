#!/usr/bin/env python3
"""Offline font-use witness on exact historic HTML/CSS; body resources are explicit and hashed."""
import argparse,hashlib,json,re
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser(description=__doc__)
for n in ('site-root','manifest','assets','fonts','chromium'): p.add_argument('--'+n,type=Path,required=True)
a=p.parse_args()
def sha(data): return hashlib.sha256(data).hexdigest()
assert sha(a.chromium.read_bytes())=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
index=json.loads((a.site_root/'observations.json').read_bytes())
assert sha((a.site_root/'observations.json').read_bytes())=='70e40cd70ce9af4b8ed7c50723fe0709289f7a120a54b158f4d8396aa061ed01'
manifest=json.loads(a.manifest.read_bytes())
raw_fonts={f['url']:f for f in json.loads(a.fonts.read_bytes()) if f.get('woff2')}
includes=['https://www.mozilla.org/en-US/','https://react.dev/']
def capture(browser, url, fill):
    main=next(r for r in index['results'] if r['final_url']==url)
    row=next(r for r in manifest['rows'] if r['final_url']==url)
    html=(a.site_root/'working-inputs'/Path(main['chromium_png']).with_suffix('.html')).read_bytes()
    assert sha(html)==main['main_html_sha256']==row['main_html_sha256']
    assets={url:('text/html; charset=utf-8',html)}
    for r in row['ordered_stylesheet_occurrences']:
        f=r['known_pin']; css=(a.assets/('asset-'+f['sha256'])).read_bytes()
        assert sha(css)==f['sha256'] and len(css)==f['bytes']
        assets[r['url']]=('text/css; charset=utf-8',css)
    if fill:
        for ref, r in raw_fonts.items():
            if urlsplit(ref).netloc!=urlsplit(url).netloc: continue
            body=(a.assets/r['name']).read_bytes()
            assert body[:4]==b'wOF2' and sha(body)==r['sha256'] and len(body)==r['bytes']
            assets[ref]=('font/woff2',body)
    ctx=browser.new_context(offline=True,java_script_enabled=False,service_workers='block',
        viewport={'width':1280,'height':800},device_scale_factor=1,locale='en-US',timezone_id='UTC',color_scheme='light')
    requests={}
    def route(handler):
        u=handler.request.url; kind=handler.request.resource_type; matched=u in assets and handler.request.method=='GET'
        requests[u]=(kind,matched)
        if matched:
            m,body=assets[u]
            handler.fulfill(status=200,body=body,headers={'Content-Type':m,'Content-Security-Policy':
                "default-src 'none'; style-src 'self' 'unsafe-inline'; img-src * data:; font-src * data:; script-src 'none'"})
        else:
            handler.abort()
    ctx.route('**/*',route)
    page=ctx.new_page()
    resp=page.goto(url,wait_until='load',timeout=30000)
    assert resp.ok and page.url==url
    page.evaluate("() => document.fonts.ready.then(() => true)")
    cdp=ctx.new_cdp_session(page)
    cdp.send('DOM.enable')
    cdp.send('CSS.enable')
    root=cdp.send('DOM.getDocument')['root']['nodeId']
    witnesses=page.evaluate('''() => {
      const p = [...document.querySelectorAll('h1,h2,h3,main p,header a,main a,button,code')];
      const selectors=new Map();
      for (const e of p) {
        const r=e.getBoundingClientRect(),c=getComputedStyle(e);
        if (!e.childNodes.length || !e.textContent.trim() || r.bottom<=0||r.left>=innerWidth||r.right<=0||r.top>=innerHeight||
            c.visibility!='visible'||r.width<1||r.height<1) continue;
        const quality=[e.localName,c.fontFamily,c.fontWeight,c.fontStyle].join('|');
        if (selectors.has(quality)) continue;
        const selector=[];
        for (let f=e;f&&f!==document.documentElement;f=f.parentElement) {
          let rank=1; for(let g=f;g.previousElementSibling;g=g.previousElementSibling) ++rank;
          selector.unshift(f.localName+':nth-child('+rank+')');
        }
        selectors.set(quality,{selector:selector.join(' > '),tag:e.localName,fontFamily:c.fontFamily,fontWeight:c.fontWeight,fontStyle:c.fontStyle,rectPx64:[r.x,r.y,r.width,r.height].map(x=>Math.round(x*64))});
      }
      return [...selectors.values()];
    }''')
    for w in witnesses:
        ident=cdp.send('DOM.querySelector',{'nodeId':root,'selector':w['selector']})['nodeId']
        w['glyphFonts']=cdp.send('CSS.getPlatformFontsForNode',{'nodeId':ident})['fonts']
    details=page.evaluate('''() => Array.from(document.fonts).filter(f=>f.status!=='unloaded').map(f=>({family:f.family,weight:f.weight,style:f.style,status:f.status}))''')
    pan=page.screenshot(animations='disabled')
    ctx.close()
    return dict(url=url,png_sha256=sha(pan),font_requests=[dict(url=k,fulfilled=v[1]) for k,v in sorted(requests.items()) if v[0]=='font'],
                blocked_nonfont_requests=sum(v[0]!='font' and not v[1] for v in requests.values()),css_fonts=details,witnesses=witnesses)
res=[]
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking'])
    for url in includes:
        no=capture(b,url,False); yes=capture(b,url,True)
        assert yes['font_requests'] and all(r['fulfilled'] for r in yes['font_requests'])
        assert no['png_sha256']!=yes['png_sha256']
        res.append(dict(url=url,without_retrieved_fonts=no,with_retrieved_fonts=yes))
    b.close()
print(json.dumps(dict(schema=1,scope='Historical HTML/CSS sha-pinned; font bytes retrieved directly, no historical response SHA. Only supplied original-response bodies over offline Chromium routing. Page scripts disabled. No claiming render parity or Zig support.',results=res),indent=2))
