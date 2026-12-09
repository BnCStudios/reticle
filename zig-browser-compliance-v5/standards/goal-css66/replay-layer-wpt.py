"""Whole exact pinned WPT harness assertions for ordinary CSS layer cases.

Chromium runs untouched testharness.js, report.js, and HTML. The native
adapter extracts only the closed, digest-matched CSSOM operations and maps
their upstream assertions to the real Zig cascade; no browser DOM/script
coverage is inferred.
"""
import argparse, hashlib, json, re, subprocess
from pathlib import Path
from urllib.parse import urlsplit
from playwright.sync_api import sync_playwright
PIN='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
FIXTURES={
 'layer-basic.html':'03af0e7afcc5b1b7a39657f61e49fd9f898b3e60bfd8760bec22a7bf50cb1b75',
 'layer-important.html':'10bf97f54563b7db36c600c3ad6e18243dba0a9204b60b4a10fda5e9de2b0096',
 'layer-vs-inline-style.html':'3d6d5789b9d017c7c4b6a5625eed7393c7393713ff24435437a192b60c478984',
 'layers-basic.html':'0199736f190abaf7b17efa8969d332a92a8baa51c3864e05c3e31b91f68f2d8c',
}
HARNESS={
 'resources/testharness.js':'dd841a084662637b32b7f064b1816ab0b35f89d1',
 'resources/testharnessreport.js':'405a2d8b06f00fe8292e0e9d5b917e193cfd416c',
}
PREFIX='css/css-cascade/'
def sha(b):return hashlib.sha256(b).hexdigest()
def git(repo,p):return subprocess.check_output(['git','-C',str(repo),'show',f'{PIN}:{p}'])
def blob(b):return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def input_rows(name,source):
 if name in ('layer-basic.html','layer-important.html'):
    # Frozen block applies each CSS string to the two unchanged <target> tags,
    # checking computed color with the matching per-case assertion label.
    assert re.findall(r'<target class="([^"]+)"></target>',source)==['first','second']
    assert 'assert_equals(window.getComputedStyle(target).color, \'rgb(0, 128, 0)\',' in source
    cases=re.findall(r"title: '([^']+)',\s*style: `([^`]+)`",source)
    assert len(cases)==source.count('title:') and all('${' not in css for _,css in cases)
    return {title:[dict(css=css,tag='target',id='',class_=cls,inline='',expected={'color':'rgb(0, 128, 0)'})
        for cls in ('first','second')] for title,css in cases}
 if name=='layer-vs-inline-style.html':
    css_base,=re.findall(r'<style>(.*?)</style>',source,re.S)
    assert re.findall(r'<div id="([^"]+)"></div>',source)==['target','reference']
    assert 'assert_equals(getComputedStyle(target).backgroundColor,' in source
    cases=re.findall(r"title: '([^']+)',\s*style: '([^']+)',\s*inlineStyle: '([^']+)'",source)
    assert len(cases)==source.count('title:')==4
    return {title:[
       dict(css=css_base+css,tag='div',id='target',class_='',inline=inline,expected={'backgroundColor':'rgb(0, 128, 0)'}),
       dict(css=css_base+css,tag='div',id='reference',class_='',inline='',expected={'backgroundColor':'rgb(0, 128, 0)'})
    ] for title,css,inline in cases}
 if name=='layers-basic.html':
    css,=re.findall(r'<style>(.*?)</style>',source,re.S)
    assert '<p id="testP">Test paragraph</p>' in source
    expected=dict(re.findall(r'assert_equals\(styles\.(\w+), "([^"]+)"\);',source))
    assert set(expected)=={'color','backgroundColor','fontSize'}
    return {None:[dict(css=css,tag='p',id='testP',class_='',inline='',expected=expected)]}
 raise ValueError(name)
def native(probe,row):
 payload='\0'.join(row[k] for k in ('css','tag','class_','id','inline')).encode()
 r=subprocess.run([probe],input=payload,capture_output=True,timeout=4)
 if r.returncode:return {'rejected':r.stderr.decode().strip()},False
 got=json.loads(r.stdout)
 return got,all(got.get(k)==v for k,v in row['expected'].items())
def main():
 p=argparse.ArgumentParser(description=__doc__)
 for k in ('repo','chromium','native','output'):p.add_argument('--'+k,type=lambda x:Path(x).resolve(),required=True)
 a=p.parse_args();assert sha(a.chromium.read_bytes())==CHROME
 native_sha=sha(a.native.read_bytes())
 helpers={n:git(a.repo,n) for n in HARNESS}
 assert {n:blob(b) for n,b in helpers.items()}==HARNESS
 proofs={}
 with sync_playwright() as pw:
  browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,args=['--disable-background-networking','--disable-sync','--host-resolver-rules=MAP * ~NOTFOUND'])
  for name,digest in FIXTURES.items():
   path=PREFIX+name
   raw=git(a.repo,path)
   assert sha(raw)==digest
   runs=input_rows(name,raw.decode())
   context=browser.new_context(viewport={'width':1280,'height':800},service_workers='block',offline=True)
   requested=[]
   def route(r):
    n=urlsplit(r.request.url).path.lstrip('/')
    requested.append(n)
    if n==path:r.fulfill(status=200,content_type='text/html; charset=UTF-8',body=raw)
    elif n in helpers:r.fulfill(status=200,content_type='application/javascript',body=helpers[n])
    else:r.abort()
   context.route('**/*',route)
   page=context.new_page()
   errors=[]
   page.on('pageerror',lambda err:errors.append(str(err)))
   page.add_init_script("""document.addEventListener('DOMContentLoaded',()=>{
      add_completion_callback((tests,status)=>{ window.__zigLayerObserved={
        status:status.status, tests:tests.map(t=>({name:t.name,status:t.status,message:t.message}))
      }; });
   });""")
   page.goto('https://wpt.invalid/'+path,wait_until='load')
   page.wait_for_function('window.__zigLayerObserved !== undefined',timeout=12000)
   got=page.evaluate('window.__zigLayerObserved')
   context.close()
   expected_names=set(runs)-{None}
   assert got['status']==0 and not errors,(path,got,errors)
   assert set(requested)==set(helpers)|{path},requested
   assert len(got['tests'])==len(runs) and all(t['status']==0 for t in got['tests']),got
   if expected_names:assert {t['name'] for t in got['tests']}==expected_names
   native_out=[]
   for title,rows in runs.items():
    for row in rows:
     result,match=native(a.native,row)
     native_out.append(dict(title=title,subject=row['id'] or row['class_'],expected=row['expected'],result=result,match=match))
   wins=sum(x['match'] for x in native_out)
   proofs[path]=dict(source_sha256=digest,git_blob=blob(raw),requested=requested,chromium=got,native_assertion_count=sum(len(x['expected']) for x in native_out),
                    native_rows=native_out,all_matching=wins==len(native_out))
   print(path,'stock chromium reports',len(runs),'pass; native',wins,'/',len(native_out),flush=True)
  browser.close()
 assert sha(a.native.read_bytes())==native_sha
 a.output.write_text(json.dumps(dict(revision=PIN,chromium_sha256=CHROME,native_sha256=native_sha,scope='complete stock CSSOM operation adapter; no DOM execution or paint claims',
        approved_resource_git_blobs=HARNESS,verified_ids=[('/'+n) for n,r in proofs.items() if r['all_matching']],results=proofs),indent=2)+"\n")
if __name__=='__main__':main()
