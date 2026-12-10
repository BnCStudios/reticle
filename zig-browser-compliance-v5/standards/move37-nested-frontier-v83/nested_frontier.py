import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright
import sys

baseline, candidate, chrome, wpt = map(Path, sys.argv[1:5])
sha = lambda x: hashlib.sha256(x).hexdigest()
base = 'body{margin:0;background:white}.outer{display:block;container-type:inline-size;width:160px;height:60px}.inner{display:block;width:80px;height:32px}.target{display:block;width:20px;height:15px;background:red}'
test = '.target{background:lime}'
def scope(prelude, content):
    return '@container '+prelude+'{'+content+'}'
def fixture(extra, body='<div class=outer><div class=target></div></div>'):
    return ('<!doctype html><html><head><style>'+base+extra+'</style></head><body>'+body+'</body></html>').encode()
nested = '<div class=outer><div class=inner><div class=target></div></div></div>'
cases = {
 'single_integer_host': (fixture(scope('(width > 120px)',test)), ['rgb(0, 255, 0)']),
 'group_stack_true': (fixture(scope('(width > 120px)',scope('(width < 170px)',test))), ['rgb(0, 255, 0)']),
 'group_stack_outer_false': (fixture(scope('(width > 200px)',scope('(width < 170px)',test))), ['rgb(255, 0, 0)']),
 'group_stack_inner_false': (fixture(scope('(width > 120px)',scope('(width > 170px)',test))), ['rgb(255, 0, 0)']),
 'media_inside_container_true': (fixture(scope('(width > 120px)','@media (min-width:400px){'+test+'}')), ['rgb(0, 255, 0)']),
 'nested_normal_inner_selects_outer': (fixture(scope('(width > 120px)',test), nested), ['rgb(0, 255, 0)']),
 'nested_nearest_eligible_false_no_fallback': (fixture('.inner{container-type:inline-size}'+scope('(width > 120px)',test), nested), ['rgb(255, 0, 0)']),
 'independent_siblings': (fixture('.small{width:80px}.large{width:160px}'+scope('(width > 120px)',test), '<div class="outer small"><div class=target></div></div><div class="outer large"><div class=target></div></div>'), ['rgb(255, 0, 0)','rgb(0, 255, 0)']),
 'only_named_query_missing': (fixture(scope('absent (width > 120px)',test)), ['rgb(255, 0, 0)']),
 'named_hosts_cross_selectors': (fixture('.outer{container-name:outside}.inner{container-type:inline-size;container-name:inside}'+scope('inside (width = 80px)',scope('outside (width = 160px)',test)), nested), ['rgb(0, 255, 0)']),
 'size_block_axis': (fixture('.outer{container-type:size}'+scope('(height > 40px)',test)), ['rgb(0, 255, 0)']),
}
args = ['snapshot','--certify-static','--fixed-first-frame','--standards-body-flow','--container-first-frame','--viewport','400','160']
def native(binary, doc):
    r = subprocess.run([str(binary.resolve()),*args],input=doc,capture_output=True,timeout=15)
    if not r.returncode:
        return {'result':'frame','receipt':json.loads(r.stdout)['certificate']['container_frame']}
    return {'result':'refused','message':r.stderr.decode().splitlines()[0],'stdout_len':len(r.stdout)}
results = {}
with sync_playwright() as pw:
    chromium = pw.chromium.launch(executable_path=str(chrome.resolve()),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    for k,(doc, expected) in cases.items():
        c=chromium.new_context(viewport={'width':400,'height':160},offline=True,java_script_enabled=False,service_workers="block")
        p=c.new_page(); p.route('**/*',lambda route:route.fulfill(status=200,body=doc,content_type='text/html') if route.request.url=='https://fixture.invalid/' else route.abort())
        assert p.goto('https://fixture.invalid/').ok
        colors=p.evaluate("() => [...document.querySelectorAll('.target')].map(e=>getComputedStyle(e).backgroundColor)")
        assert colors==expected,(k,colors,expected)
        c.close()
        b,c=native(baseline,doc),native(candidate,doc)
        assert b==c,(k,b,c)
        results[k]={'sha256':sha(doc),'zig':b,'chromium_target_backgrounds':colors}
    chromium.close()
exact={}
for key in ['container-nested.html','deep-nested-inline-size-containers.html','multiple-conditions-001.html','display-in-container.html']:
    doc=(wpt/key).read_bytes()
    exact[key]={'sha256':sha(doc),'v82':native(baseline,doc),'v83_cq':native(candidate,doc)}
print(json.dumps({'owned':results,'wpt_exact_intake_only':exact,'pins':{k:sha(p.read_bytes()) for k,p in [('v82',baseline),('cq',candidate),('chromium',chrome)]}},indent=2))
