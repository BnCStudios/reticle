#!/usr/bin/env python3
"""Observe exact WPT XML-shaped HTML byte fixtures in pinned Chromium."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright

CHROMIUM='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
ROOT='https://xml-prescan-fixture.invalid'
DIRECTORY='html/syntax/xmldecl/'
ORIGINALS={
    DIRECTORY+'xmldecl-1.html':'e4ded6cf75769c8925d1611ba42f84525107f47a2721afc1b4df5b14a466fef5',
    DIRECTORY+'xmldecl-2.html':'b95d6ab3ee931f2cf0f623aaf3b09a9c110fdf9378b24076c44a5015fab6d861',
    DIRECTORY+'support/test_support.js':'34ccd690cd74df743564c9dbbd660370d28ed75463022a2f0569cf90dd4d9e6b',
}

def d(b):
    return sha256(b).hexdigest()

def content_type(path):
    header=path.with_name(path.name+'.headers')
    if not header.exists():
        return 'text/html'
    (name,body) = header.read_text(encoding='ascii').strip().split(':', 1)
    assert name.lower()=='content-type'
    assert body.strip().lower() in ('text/html','text/html; charset=utf-8')
    return body.strip()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--chromium',type=Path,required=True)
    p.add_argument('--wpt',type=Path,required=True,help='Existing pinned WPT checkout root')
    p.add_argument('--out',type=Path,required=True)
    a=p.parse_args()
    executable=a.chromium.resolve(strict=True)
    assert d(executable.read_bytes())==CHROMIUM
    assert all(d((a.wpt/k).read_bytes())==v for k,v in ORIGINALS.items())
    tests=[]
    with sync_playwright() as playwright:
        with playwright.chromium.launch(executable_path=str(executable),chromium_sandbox=True,
                                        args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as chrome:
            for name in ('xmldecl-1.html','xmldecl-2.html'):
                scope=chrome.new_context(offline=True,service_workers='block')
                page=scope.new_page()
                seen={}
                def route(request):
                    url=request.request.url
                    u=urlsplit(url)
                    key=u.path.lstrip('/')
                    allowed=(key in ORIGINALS or
                             key in ('resources/testharness.js','resources/testharnessreport.js') or
                             (key.startswith(DIRECTORY+'support/') and
                              key.split('/')[-1].split('.')[0].replace('-','').isalnum() and key.endswith(('.htm','.html'))))
                    if u.scheme!='https' or u.netloc!=urlsplit(ROOT).netloc or u.query or u.fragment or not allowed:
                        request.abort()
                        return
                    path=a.wpt/key
                    body=path.read_bytes()
                    mime='application/javascript' if key.endswith('.js') else content_type(path)
                    seen[key]={'body_sha256':d(body),'content_type':mime}
                    request.fulfill(status=200,body=body,content_type=mime)
                page.route('**/*',route)
                page.goto(ROOT+'/'+DIRECTORY+name,wait_until='load')
                observed=page.locator('section > div > iframe').evaluate_all('''frames=>frames.map(f=>({
                    route:new URL(f.src).pathname.slice(1),
                    expected:f.parentElement.className,
                    charset:f.contentDocument.characterSet
                }))''')
                for r in observed:
                    assert r['route'] in seen
                    tests.append({'parent':name,**r,**seen[r['route']]})
                page.close()
                scope.close()
    a.out.write_text(json.dumps({'scope':'Exact static WPT parent/child bytes at invented offline origin; observed charset only, not native iframe/JS support.',
                                'chromium_sha256':CHROMIUM,'test_source_sha256':ORIGINALS,
                                'cases':tests,'count':len(tests),
                                'chromium_mismatches':sum(x['charset']!=x['expected'] for x in tests)},indent=2)+'\n')
    print(f'{len(tests)} exact WPT child files observed')

if __name__=='__main__':
    main()
