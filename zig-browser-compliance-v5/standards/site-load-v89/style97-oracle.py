#!/usr/bin/env python3
"""Exact archived rule 97 and legacy box-sizing alias witness in pinned Chromium."""
import argparse, importlib.util, json
from pathlib import Path
from urllib.parse import urlsplit
p=argparse.ArgumentParser(description=__doc__)
for name in ('original','css-index','css-assets','pair','chromium'):
    p.add_argument('--'+name,type=Path,required=True)
a=p.parse_args()
s=importlib.util.spec_from_file_location('pair',a.pair);pair=importlib.util.module_from_spec(s);s.loader.exec_module(pair)
assert pair.sha(a.chromium.read_bytes())==pair.CHROMIUM_SHA
pair.ORIGIN='https://www.mozilla.org';pair.DOC='/en-US/'
root=a.original.read_bytes(); assert pair.sha(root)=='b890ae4c09e3bd5d5b842d2b1008a34f3ada01c6be89663d78b46510f52d7716'
row=next(r for r in json.loads(a.css_index.read_bytes())['rows'] if r['final_url']==pair.ORIGIN+pair.DOC)
routes={pair.DOC:root}
for r in row['ordered_stylesheet_occurrences']:
    pin=r['known_pin'];path=urlsplit(r['url']).path
    body=(a.css_assets/('asset-'+pin['sha256'])).read_bytes()
    assert pair.sha(body)==pin['sha256'] and len(body)==pin['bytes']
    routes[path]=body
pair.ASSETS={path:(Path(path).name,'text/html' if path==pair.DOC else 'text/css',pair.sha(body)) for path,body in routes.items()}
css=routes['/media/css/protocol-mozilla.eafbcba9bb2a.css']
selector=b'input[list],input[type=date],input[type=email],input[type=number],input[type=password],input[type=search],input[type=tel],input[type=text],input[type=time],input[type=url],textarea'
start=css.index(selector+b'{'); end=css.index(b'}',start)+1; raw=css[start:end]
assert b'-webkit-box-sizing:border-box;-moz-box-sizing:border-box;box-sizing:border-box;' in raw
js="""() => {
  const sheet=[...document.styleSheets].find(s=>s.href.includes('/protocol-mozilla.'));
  const rule=[...sheet.cssRules].find(r=>r.selectorText?.startsWith('input[list],'));
  const props=rule.style.cssText;
  const authored=[...document.querySelectorAll(rule.selectorText)].map(e=>{
    const style=getComputedStyle(e), rect=e.getBoundingClientRect();
    return {tag:e.localName,type:e.getAttribute('type'),width:rect.width,height:rect.height,boxSizing:style.boxSizing};
  });
  const trial=document.createElement('div');
  document.body.appendChild(trial);
  const permutations=[
    'width:20px;border:1px solid red;box-sizing:content-box;-webkit-box-sizing:border-box',
    'width:20px;border:1px solid red;-webkit-box-sizing:border-box;box-sizing:content-box',
    'width:20px;border:1px solid red;box-sizing:content-box;-moz-box-sizing:border-box'
  ].map(styles=>{
    trial.setAttribute('style',styles);
    return {declaration:styles,computed:getComputedStyle(trial).boxSizing,outerWidth:trial.offsetWidth};
  });
  trial.remove();
  return {webkit:CSS.supports('-webkit-box-sizing','border-box'),moz:CSS.supports('-moz-box-sizing','border-box'),props,authored,permutations};
}"""
_,data=pair.chromium(a.chromium.resolve(),routes,lambda page:page.evaluate(js))
r=data['observations']
assert r['webkit'] and not r['moz']
assert [(x['computed'],x['outerWidth']) for x in r['permutations']]==[('border-box',20),('content-box',22),('content-box',22)]
print(json.dumps(dict(schema=1,url=pair.ORIGIN+pair.DOC,raw_byte=start,raw_rule_sha256=pair.sha(raw),
    scope='Archived offline Chromium observation plus observer-only CSS alias controls. No native result.',reference=data),indent=2))
