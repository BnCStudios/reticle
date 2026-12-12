"""Run only the immutable authored landing fixture with pinned offline Chromium."""
from pathlib import Path
from argparse import ArgumentParser
from collections import Counter
import json
from playwright.sync_api import sync_playwright
import pinned_landing as m
CHROME_SHA='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
REVISION='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
REFERENCE_SHA='8e1aba04898bdd7053d68c98be4511fead682e7d0501f1069e651ce49ffd49f3'
def row(page,origin):
    e=page.locator('#target')
    label,href,color=e.evaluate("(e)=>[e.textContent,e.getAttribute('href'),getComputedStyle(e).color]")
    assert color.startswith('rgb(') and color.endswith(')')
    hex_color='#'+''.join(f'{int(x.strip()):02x}' for x in color[4:-1].split(','))
    geom=e.bounding_box();assert geom and all(int(v)==v for v in geom.values())
    assert page.url.startswith(origin)
    return {'path':page.url[len(origin):], 'link':[label,href,{k:int(v) for k,v in geom.items()},hex_color]}
def main():
    parser=ArgumentParser(description=__doc__)
    parser.add_argument('--chromium',type=Path,required=True)
    parser.add_argument('--out',type=Path,required=True)
    a=parser.parse_args()
    assert not a.out.exists() and m.digest(a.chromium.read_bytes())==CHROME_SHA
    envelope=(m.D/'reference-envelope.json').read_bytes();assert m.digest(envelope)==REFERENCE_SHA
    expected=json.loads(envelope)['chromium']
    with m.serve() as (port,wire),sync_playwright() as w:
        origin=f'http://127.0.0.1:{port}';allow={origin+path for path in m.FROZEN}
        b=w.chromium.launch(executable_path=str(a.chromium.resolve()),headless=True,chromium_sandbox=True,args=['--disable-background-networking','--disable-sync'])
        assert b.new_browser_cdp_session().send('Browser.getVersion')['revision']==REVISION
        ctx=b.new_context(service_workers='block',viewport={'width':450,'height':240},device_scale_factor=1)
        blocked=[];errors=[]
        def route(r):
            if r.request.method=='GET' and r.request.url in allow:r.continue_()
            else:blocked.append(r.request.url);r.abort()
        ctx.route('**/*',route)
        page=ctx.new_page();page.on('pageerror',lambda e:errors.append(str(e)))
        assert page.goto(origin+m.A,wait_until='load').ok
        first=row(page,origin);start=list(wire);wire.clear()
        pt=expected['point']
        assert page.locator('#target').evaluate('(a,[x,y])=>document.elementFromPoint(x,y)===a',list(pt.values()))
        with page.expect_navigation(wait_until='load'):page.mouse.click(pt['x'],pt['y'])
        final=row(page,origin)
        actual={'first':first,'landed':final,'initial_gets':start,'landing_gets':list(wire),'point':pt,'blocked':blocked,'page_errors':errors}
        for phase in ('initial_gets','landing_gets'):
            assert Counter(map(tuple,actual[phase]))==Counter(map(tuple,expected[phase]))
            # CSS and script requests may arrive in either order after HTML.
            assert actual[phase][0]==expected[phase][0]
        assert all(actual[k]==expected[k] for k in ('first','landed','blocked','page_errors','point'))
        ctx.close();b.close()
    a.out.write_text(json.dumps(actual,indent=2)+'\n')
    print(m.digest(a.out.read_bytes()))
if __name__=='__main__':main()
