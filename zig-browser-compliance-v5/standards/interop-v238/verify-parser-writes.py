"""Exact offline native HTML CLI/Chromium tree comparisons for parser writes."""
import argparse, base64, hashlib, json, re, subprocess, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
p=argparse.ArgumentParser()
for k in ("native","chromium","out","wpt","helpers"): p.add_argument("--"+k,type=Path,required=True)
a=p.parse_args()
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(a.chromium.read_bytes())=="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
start='<!doctype html><body>'
cases={
"decimal-and-thresholds": start+'''<script>document.write('<p>',1.5,'|',0.1+0.2,'|',1e-6);document.write('|',1e-7,'|',1e21,'|',1e20);document.write('|',-0,'|',9007199254740992,'</p>')</script>''',
"attribute-binary64": start+'''<script>document.write('<p title="',1.2345678901234567,'|',-5e-324,'|',1.7976931348623157e308,'">','tail</p>')</script>''',
"writeln-round-trip": start+'''<script>document.writeln('<p>',333333333.33333329,'|',-0.00000012345678901234567,'</p>')</script><p>end</p>''',
"nomodule-inline-boolean-false": start+'''<script nomodule=false>document.write('<p>wrong</p>')</script><script>document.write('<p>live</p>')</script>''',
"nomodule-typed-and-src": start+'''<script nomodule src=/never.js></script><script type="text/javascript" nomodule src=""></script><script type="application/json" nomodule>data</script><script>document.write('<p>live</p>')</script>''',
"nomodule-legacy-language": start+'''<script nomodule language=javascript>document.write('<p>wrong</p>')</script><script language=javascript>document.write('<p>live</p>')</script>''',
}
cases.update({
    "bigint-decimal": start + "<script>document.write('<p>',123456789012345678901234567890n,'|',0n,'</p>')</script>",
    "bigint-negative-arithmetic": start + "<script>document.writeln('<p>',-(2n**100n),'|',-0n,'</p>')</script><p>later</p>",
    "bigint-mixed-argument-order": start + "<script>document.write('<p>',true,'|',5n+7n,'|',null);document.write('|',undefined,'|',1.5,'</p>')</script>",
    "bigint-attribute-value": start + "<script>document.write('<p title=',999999999999999999999999n,'>ok</p>')</script>",
    "bigint-separate-script-stream": start + "<script>document.write('<p>',0xF00000000000000n,'</p>')</script><script>document.write('<p>',0b101101n,'</p>')</script>",
    "bigint-parser-insertion-context": start + "<table><script>document.write('<tr><td>',777777777777777777n,'</td></tr>')</script></table>",
})
sys.path.insert(0,str(a.helpers))
from run_wpt_tree import expected_tree
from wide_html import split_fixture_fields
originals={}
for index, (fields,pin) in enumerate(zip(split_fixture_fields((a.wpt/"html/syntax/parsing/resources/scripted_webkit01.dat").read_bytes()),(
 "f8ccb00b13f9eedddcdf66282edc4a695870f90ed2c219051d0e04954b7c8e84",
 "2036516f9dfe59231b1f26db974fbc7a99f84f3d11c796b802b2ed06e9396b57",
),strict=True),start=1):
 name=f"scripted_webkit01.dat:{index:04}"
 raw=fields["data"].removesuffix(b"\n")
 assert sha(raw)==pin and "script-on" in fields
 cases[name]=raw.decode()
 originals[name]=expected_tree(fields["document"].decode().split("\n"))
holds={
"unsupported-symbol-atomic": start+'''<script>document.write('<p>earlier</p>'); document.write(Symbol('x'))</script>''',
"object-conversion-still-held": start+'''<script>document.write('<p>',{},'</p>')</script>''',
"module-not-suppressed": start+'''<script type=module nomodule>document.write('<p>live module</p>')</script>''',
}
holds["existing-write-argument-limit"] = start + "<script>document.write('<p>',true,'|',5n+7n,'|',null,'|',undefined,'|',1.5,'</p>')</script>"
def chosen(rows):
 return [[r["kind"],r["parent"],r["value"],r["namespace"],
          sorted([[a["namespace"],a["local_name"],a["value"]] for a in r["attributes"]])]
          for r in rows]
def native(raw):
 r=subprocess.run([a.native.resolve(),"snapshot-parser-writes"],input=raw,capture_output=True,timeout=10)
 assert not r.returncode,(r.returncode,r.stderr)
 return json.loads(r.stdout)
report={"scope":"Authored scripting-enabled exact trees; not WPT population credit","chromium_sha256":sha(a.chromium.read_bytes()),"native_sha256":sha(a.native.read_bytes()),"cases":{},"atomic_holds":{}}
with sync_playwright() as play:
 b=play.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
 args=["--disable-background-networking","--host-resolver-rules=MAP * ~NOTFOUND"])
 c=b.new_context(offline=True,service_workers="block")
 for name,src in cases.items():
  source=src.encode()
  programs=re.findall(br"<script(?: [^>]*)?>(.*?)</script>",source,re.S)
  if name=="scripted_webkit01.dat:0002": programs.extend((b"document.write('2')",b"document.write('3')"))
  csp="default-src 'none'; script-src "+' '.join("'sha256-"+base64.b64encode(hashlib.sha256(x).digest()).decode()+"'" for x in programs)
  seen=[]; errors=[]; p=c.new_page(); p.on("pageerror",lambda e:errors.append(str(e)))
  u="https://local-parser-writes.invalid/"
  def route(r):
   seen.append(r.request.url)
   assert r.request.url==u and r.request.resource_type=="document"
   r.fulfill(status=200,body=source,headers={"Content-Type":"text/html; charset=utf-8","Content-Security-Policy":csp})
  p.route("**/*",route)
  p.goto(u)
  expected=p.evaluate('''() => {
   const rows=[];const walk=(parent,id)=>{for(const n of parent.childNodes){
    if(n.nodeType===1){const i=rows.length;
     rows.push({kind:"element",parent:id,value:n.localName,namespace:n.namespaceURI,
      attributes:[...n.attributes].map(a=>({namespace:a.namespaceURI,local_name:a.localName,value:a.value}))}); walk(n,i);}
    else if(n.nodeType===3)rows.push({kind:"text",parent:id,value:n.data,namespace:null,attributes:[]});
   }};walk(document,null);return rows;
  }''')
  p.close()
  assert seen==[u] and not errors,(name,seen,errors)
  data=native(source)
  assert "observation" in data,(name,data)
  actual=chosen(data["observation"]["rows"]); expected=chosen(expected)
  assert expected==actual,(name,expected,actual)
  if name in originals:
   assert expected==chosen(originals[name]),(name,expected,originals[name])
  report["cases"][name]={"input_sha256":sha(source),"tree_sha256":sha(json.dumps(expected,separators=(",",":")).encode()),"nodes":len(actual)}
 c.close(); b.close()
for name,src in holds.items():
 data=native(src.encode())
 expected_error = {"module-not-suppressed":"UnsupportedParserScriptAttributes","existing-write-argument-limit":"ArgumentLimit"}.get(name,"HostRejected")
 assert data.get("parse_error")==expected_error and "observation" not in data,(name,data)
 report["atomic_holds"][name]=data["parse_error"]
a.out.write_text(json.dumps(report,indent=2)+"\n")
