"""Reproduce pinned originals for a separate HTML serialization and fragment suite."""
from __future__ import annotations
import argparse
from concurrent.futures import ThreadPoolExecutor
from collections import Counter
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

PIN = '87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME_SHA = 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
SERIAL = 'html/syntax/serializing-html-fragments/'
FRAGMENT = 'html/syntax/parsing-html-fragments/tokenizer-modes-001.html'
COMMON = 'html/resources/common.js'
# Explicit code-reviewed admission, independent of PASS results.
FILES = [SERIAL+name for name in ('escaping.html','initial-linefeed-pre.html','outerHTML.html',
    'processing-instructions.html','serializing-cdata-in-html-document.html','serializing-lt-gt.html',
    'serializing.html','template.html')] + [FRAGMENT]
EXCLUDED = {SERIAL+'range-on-pi-contextual-fragment-crash.html':'crash case outside serializer scope'}

HARNESS = re.compile(rb'<script src=(?:"/resources/testharness\.js"|/resources/testharness\.js)></script>')
REPORT = re.compile(rb'<script src=(?:"/resources/testharnessreport\.js"|/resources/testharnessreport\.js)></script>')
COMMON_TAG = b'<script src="../../resources/common.js"></script>'

class Evidence(HTMLParser):
    def __init__(self):
        super().__init__()
        self.capture = False
        self.out = ''

    def handle_starttag(self, tag, attrs):
        if tag == 'pre' and dict(attrs).get('id') == 'instrumented-html-wpt-result':
            self.capture = True

    def handle_endtag(self, tag):
        if tag == 'pre':
            self.capture=False

    def handle_data(self, data):
        if self.capture:
            self.out += data

def digest(value):
    return hashlib.sha256(value).hexdigest()

def original(wpt, name, manifest):
    data=(wpt/name).read_bytes()
    assert manifest[name]==hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
    return data

def reference(wpt, name, manifest, chrome, capture):
    data=original(wpt,name,manifest)
    adapter=capture+(b'\ncurrentFragmentTokenizer = true;' if name==FRAGMENT else b'')
    if name in [SERIAL+'serializing-lt-gt.html',SERIAL+'initial-linefeed-pre.html']:
        adapter += b"\nparseSelector='id';"
    if name==SERIAL+'serializing.html':
        adapter += b"\nparseSelector='test-child';" 
    assert b'</script' not in adapter.lower()
    modified,n=HARNESS.subn(lambda _: b'<script>'+adapter+b'</script>',data)
    assert n==1,(name,'harness')
    modified,n=REPORT.subn(b'',modified)
    assert n==1,(name,'report')
    if name==SERIAL+'outerHTML.html':
        common=original(wpt,COMMON,manifest)
        assert b'</script' not in common.lower() and modified.count(COMMON_TAG)==1
        modified=modified.replace(COMMON_TAG,b'<script>'+common+b'</script>')
    # Restrict the exact reviewed scripts to their owned documents. No public endpoints can be loaded.
    policy=b'<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'; connect-src data:">'
    m=re.match(rb'(?i)<!doctype html>',modified)
    assert m is not None
    modified=modified[:m.end()]+policy+modified[m.end():]
    with TemporaryDirectory(prefix='html83-wpt-') as d:
        box=Path(d)
        document=box/'fixture.html'
        document.write_bytes(modified)
        r=subprocess.run([chrome,'--headless','--disable-background-networking','--no-first-run',
            '--no-default-browser-check','--disable-sync','--virtual-time-budget=2000','--dump-dom','--host-resolver-rules=MAP * ~NOTFOUND',
            '--user-data-dir='+str(box/'profile'),document.as_uri()],capture_output=True,check=True,timeout=35)
    evidence=Evidence()
    evidence.feed(r.stdout.decode())
    return name, data, json.loads(evidence.out)

def native(binary, args, data):
    r=subprocess.run([binary,*args],input=data,capture_output=True,timeout=8)
    if r.returncode!=0:
        raise ValueError(r.stderr.decode('utf-8','replace'))
    return json.loads(r.stdout)

def score(binary, groups):
    result=[]
    for name, source, tests in groups:
        results=[]
        for index,case in enumerate(tests,1):
            row={'id':name+'#'+str(index), 'name':case.get('name','(unnamed)'), 'chromium_assertions':case['assertions'],
                 'chromium_failure':case['error'], 'observations':[]}
            if not case['assertions'] or case['error']:
                row['status']='unsupported' if case['error']=='async test outside synchronous adapter' else 'reference_failure' if case['error'] else 'harness_group'
                results.append(row)
                continue
            for snap in case['snapshots']:
                payload=json.dumps(snap['input'],ensure_ascii=False,separators=(',',':')).encode()
                actual=native(binary,['serialize-tree',snap['mode'],snap['scripting']],payload)['html']
                row['observations'].append({'input_sha256':digest(payload),'operation':snap['mode'],
                    'chromium_and_upstream_sha256':digest(snap['observed'].encode()),
                    'zig_sha256':digest(actual.encode()), 'match':actual==snap['observed']})
                if actual!=snap['observed']:
                    row['observations'][-1].update(chromium=snap['observed'],zig=actual)
                if snap['parseSelector']:
                    parsed=native(binary,['serialize-element',snap['mode'],*snap['parseSelector'],snap['scripting']],source)['html']
                    row['observations'].append({'input_sha256':digest(source),'operation':'parse-document-and-serialize-'+snap['mode'],
                       'chromium_html':snap['observed'],'zig_html':parsed,'match':parsed==snap['observed']})
            if name==FRAGMENT:
                assert len(case['fragments'])==len(case['snapshots'])==1
                f,s=case['fragments'][0],case['snapshots'][0]
                payload=f['source'].encode()
                got=native(binary,['serialize-fragment','html',f['context'],f['scripting']],payload)
                row['observations'].append({'input_sha256':digest(payload),'operation':'parse-and-serialize-fragment',
                    'chromium_html':s['observed'], 'zig_html':got['html'], 'zig_elements':got['elements'],
                    'match':got['html']==s['observed'] and got['elements']==0})
            if not row['observations']:
                row['status']='unsupported'
            else:
                row['status']='pass' if all(x['match'] for x in row['observations']) else 'mismatch'
            results.append(row)
        result.append({'wpt_file':name, 'source_sha256':digest(source), 'status_counts':dict(Counter(x['status'] for x in results)),
            'subtests':results})
    return result

def main():
    p=argparse.ArgumentParser()
    for opt in ('wpt','chromium','native','out'):
        p.add_argument('--'+opt,type=Path,required=True)
    a=p.parse_args()
    assert digest(a.chromium.read_bytes())==CHROME_SHA
    home=Path(__file__).resolve().parent
    manifest=json.loads((home/'pinned-files.json').read_bytes())
    assert sorted(k for k in manifest if k.startswith(SERIAL))==sorted(set(EXCLUDED)|{f for f in FILES if f.startswith(SERIAL)})
    with ThreadPoolExecutor(3) as pool:
        data=list(pool.map(lambda n:reference(a.wpt,n,manifest,a.chromium,(home/'capture.js').read_bytes()),FILES))
    rows=score(a.native,data)
    summary={}
    for scope, group in [('html_serialization', [x for x in rows if x['wpt_file'].startswith(SERIAL)]), ('fragment_tokenizer_modes',[x for x in rows if x['wpt_file']==FRAGMENT])]:
        summary[scope]=dict(Counter(t['status'] for x in group for t in x['subtests']))
    a.out.write_text(json.dumps({'wpt_revision':PIN,'chromium_sha256':CHROME_SHA,'unrun_files':EXCLUDED,
        'native_sha256':digest(a.native.read_bytes()),'summary':summary,'files':rows},indent=2,sort_keys=True)+'\n')
    print(json.dumps(summary))
    print([(x['wpt_file'],x['status_counts']) for x in rows])
if __name__=='__main__':
    main()
