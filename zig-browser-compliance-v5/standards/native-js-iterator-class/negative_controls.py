"""Ensure new class accessor syntax has ordinary early errors and Reflect positive controls."""
import argparse, hashlib, json, subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
D=Path(__file__).resolve().parent; R=D.parent
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--candidate',required=True,type=Path)
p.add_argument('--chromium',type=Path)
p.add_argument('--output',required=True,type=Path)
a=p.parse_args()
chrome=a.chromium or next(x for x in (R/'chromium-reference-local/browsers').rglob('chrome-headless-shell') if x.is_file())
assert hashlib.sha256(chrome.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
def call(src):
 q=subprocess.run([a.candidate,'--phase-json'],input=src,capture_output=True,text=True,check=True,timeout=10)
 assert not q.stderr
 return json.loads(q.stdout)
CASES={
 'getter_nonzero_arity':'class Carrier { get slot(x){} }',
 'setter_zero_arity':'class Carrier { set slot(){} }',
 'setter_rest':'class Carrier { set slot(...v){} }',
 'named_get_constructor':'class Carrier { get constructor(){} }',
 'static_literal_prototype':'class Carrier { static get "prototype"(){} }',
}
positive="""
function Parent(n){this.n=n}
function NewTarget(){}
NewTarget.prototype={marker:true};
var obj=Reflect.construct(Parent,[8],NewTarget);
assert.sameValue(obj.n,8);
assert.sameValue(obj.marker,true);
assert.sameValue(Object.getPrototypeOf(obj),NewTarget.prototype);
assert.throws(TypeError,function(){Reflect.construct(Parent,[],Iterator.prototype.join)});
"""
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,headless=True)
 assert b.new_browser_cdp_session().send('Browser.getVersion')['revision']=='@03768130ff041b65ae5b9ec12e4f1902756ffb44'
 ctx=b.new_context(offline=True,service_workers='block')
 page=ctx.new_page()
 out={}
 for name,src in CASES.items():
  c=page.evaluate("src=>{try{Function(src);return 'parsed';}catch(e){return e.name;}}",src)
  n=call(src)
  assert c=='SyntaxError' and n=={'error_name':'InvalidSyntax','assertions':0,'assertion_failed':False,'phase':'parse'},(name,c,n)
  out[name]={'chrome':c,'candidate':n}
 code='''s=>{let n=0;let assertion={sameValue:(a,b)=>{if(!Object.is(a,b))throw Error('mismatch');n++},throws:(ctor,f)=>{try{f()}catch(e){if(e.constructor===ctor){n++;return}throw e}throw Error('missing throw')}};Function('assert',s)(assertion);return n;}'''
 c=page.evaluate(code,positive)
 n=call(positive)
 assert c==4 and not n['error_name'] and not n['assertion_failed'] and n['assertions']==4,(c,n)
 out['ordinary_reflect_construct_with_false_and_true_newtarget']={'chrome_assertions':c, 'candidate':n}
 ctx.close();b.close()
a.output.write_text(json.dumps(out,indent=2)+'\n')
print('Five class syntax rejections and genuine positive/negative Reflect constructor checks agree.')
