#!/usr/bin/env python3
"""Measure the exact archived reset selector at the certified rule 35 boundary."""
import argparse, importlib.util, json
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for name in ('original','css-index','css-assets','pair','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair)
pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
pair.ORIGIN='https://www.mozilla.org';pair.DOC='/en-US/'
root=a.original.read_bytes()
assert pair.sha(root)=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
row=next(r for r in json.loads(a.css_index.read_bytes())['rows'] if r['final_url']==pair.ORIGIN+pair.DOC)
routes={pair.DOC:root}
for r in row['ordered_stylesheet_occurrences']:
    pin=r['known_pin']; body=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
    assert pair.sha(body)==pin['sha256'] and len(body)==pin['bytes']
    routes[urlsplit(r['url']).path]=body
pair.ASSETS={path:(Path(path).name,'text/html' if path==pair.DOC else 'text/css',pair.sha(body)) for path,body in routes.items()}
def observe(page):
    return page.evaluate("""() => {
      const obs=[];
      const walk=(rs,href)=>{for(const r of rs) {
        if(r.type===CSSRule.STYLE_RULE){obs.push({selector:r.selectorText,style:r.style.cssText,href});continue;}
        if(r.type===CSSRule.FONT_FACE_RULE || r.type===CSSRule.KEYFRAMES_RULE)continue;
        if(r.type===CSSRule.MEDIA_RULE&&!matchMedia(r.conditionText).matches)continue;
        if(r.type===CSSRule.SUPPORTS_RULE&&!CSS.supports(r.conditionText))continue;
        if(r.cssRules)walk(r.cssRules,href);
      }};
      for(const sheet of document.styleSheets)walk(sheet.cssRules,sheet.href);
      const r=obs[34]; return {...r,branches:r.selector.split(`,`).map(t=>({tag:t.trim(),matches:document.querySelectorAll(t.trim()).length}))};
    }""")
_,data=pair.chromium(a.chromium.resolve(),routes,observe)
r=data['observations']
assert r['href']==pair.ORIGIN+'/media/css/protocol-mozilla.eafbcba9bb2a.css'
expected=b'blockquote,body,dd,dl,dt,figcaption,figure,h1,h2,h3,h4,h5,h6,hr,html,li,ol,p,pre,table,ul'
body=routes[urlsplit(r['href']).path]
selector=expected+b'{margin:0;padding:0}'
assert body.count(selector)==1 and body.index(selector)==8386
assert r['selector'].replace(' ','').encode()==expected and len(r['branches'])==21
assert sum(o['matches']>0 for o in r['branches'])==10
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,native_normalized_rule=35,native_normalized_byte=5786,
  raw_stylesheet_byte=body.index(selector),scope='Exact archived offline Chromium author sheet and matching static DOM. No native selector support claim.',
  raw_rule_sha256=pair.sha(selector),reference=data),indent=2))
