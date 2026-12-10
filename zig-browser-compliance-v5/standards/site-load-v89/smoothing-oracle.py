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
includes=['https://www.mozilla.org/en-US/']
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
    data=page.evaluate("""() => {
      const k='-webkit-font-smoothing', m='-moz-osx-font-smoothing';
      return {webkit:CSS.supports(k,'antialiased'),moz:CSS.supports(m,'grayscale'),
              computed:getComputedStyle(document.body).getPropertyValue(k),
              family:getComputedStyle(document.body).fontFamily};
    }""")
    variants=[]
    for value in ('original','auto','antialiased','subpixel-antialiased','none'):
        if value!='original':
            observed=page.evaluate("""v=>{document.body.style.setProperty('-webkit-font-smoothing',v,'important');
                                       return getComputedStyle(document.body).getPropertyValue('-webkit-font-smoothing');}""",value)
        else:
            observed=data['computed']
        png=page.screenshot(animations='disabled')
        variants.append(dict(value=value,computed=observed,png_sha256=sha(png)))
    ctx.close()
    assert data['webkit'] and not data['moz']
    assert data['computed']=='antialiased'
    assert len({row['png_sha256'] for row in variants})==1
    assert variants[-1]['computed']=='none'
    return dict(url=url,fonts_available=fill,properties=data,variant_pixels=variants)
res=[]
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking'])
    for url in includes:
        no=capture(b,url,False); yes=capture(b,url,True)
        assert no['variant_pixels'][0]['png_sha256']!=yes['variant_pixels'][0]['png_sha256']
        res.append(dict(url=url,without_retrieved_fonts=no,with_retrieved_fonts=yes))
    b.close()
print(json.dumps(dict(schema=1,scope='Exact archived HTML and CSS, stock Linux Chromium only. Fonts requested from authorized original URLs; unrelated resources blocked offline. Original and controlled computed smoothing values measured, not portable render or standard evidence.',results=res),indent=2))
