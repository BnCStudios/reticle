from pathlib import Path
from hashlib import sha256
from playwright.sync_api import sync_playwright
import json,subprocess,sys
chrome,binary=map(Path,sys.argv[1:3])
assert sha256(chrome.read_bytes()).hexdigest()=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
cases=[
('template','<thead><tr><td>A<tbody><tr><td>B</tbody><tfoot><tr><td>C'),
('template','<td>A</td><tr><td>B</td></tr>'),
('template','<tr><td>A</td></tr><p>B</p><tbody><tr><td>C'),
('template','<td>A</td>abc<b>B</b><td>C'),
('template','<col>keep<p>mark</p><col><template><b>T</b></template><col>'),
('template','<caption>A</caption><colgroup>text<col></colgroup><tr><td>B'),
('div','<p>a<template><b>b</b></template>c<div>d</div>'),
('div','<table><template><tr><td>A</template><tr><td>B</table>'),
('div','<table>A<template><tr><td>B</template>C<tr><td>D</table>E'),
('div','<section><form><template><form id=i><input></form></template><input></form>'),
('div','<table><tbody><template><td>T</template><tr><td>X</td></tr></tbody></table>'),
('div','<p>A&#0;B&#13;C&amp;D<fallback>x</fallback>E'),
('div','<div>A<!--B-->C</div><div>D&amp;E&#65;&#x42;</div>'),
('div','<div>A<!---->B</div><pre>\nC</pre><textarea>\nD</textarea>'),
('tbody','A<b>B</b>C<tr><td>D<div>E</div></td></tr>F'),
('tr','A<b>B</b>C<td>D</td>Text<td>E</td>F'),
('select','B<option>A</option><input value=x><p>C</p><option>D</option>'),
('select','<hr>one<optgroup><option>A<hr>two<option>B</option></optgroup>'),
('table','x<caption>Title</caption>y<colgroup><col></colgroup>z<tbody><tr><td>X'),
('table','<template><td>A</template><col><tbody>B<tr><td>C'),
('table','<tbody> \n<tr><td>C</td></tr></tbody>'),
('table','<tbody>A<tr>B<td>C</td></tr>X</tbody>Y'),
('table','<tbody><b>A</b><tr><td>B</td></tr></tbody>'),
('table','<tbody><tr><td><table><tbody>N<tr><td>I</td></tr></tbody></table></td></tr></tbody>'),
('div','<table><tbody>A<tr><td>B</td></tr></tbody></table>'),
('tbody','<tr>A<td>B</td></tr>'),
]
pinned_ids={}
if len(sys.argv)>3:
 from re import search
 root=Path(sys.argv[3])
 for name in ('tests6.dat','tests_innerHTML_1.dat'):
    f=root/name
    digest=sha256(f.read_bytes()).hexdigest()
    for idx,record in enumerate(f.read_text().split('#data\n')[1:],1):
        ctx=search(r'#document-fragment\n(table|tbody|tfoot|thead|tr)\n',record)
        raw=record.split('\n#',1)[0]
        if ctx and not any(f'<{k}' in raw.lower() for k in ('script','link','img','iframe','object','audio','video','base','style')):
            pinned_ids[len(cases)]={'file':name,'sha256':digest,'record':idx}
            cases.append((ctx[1],raw))
JS='''([context,html])=>{
const root=document.createElement(context); root.innerHTML=html;
const rows=[];
const walk=(p,owner)=>{for(const e of p.childNodes){
 if(e.nodeType!==1&&e.nodeType!==3) continue;
 let parent=rows.length;
 rows.push(e.nodeType===1?['element',owner,e.localName,e.namespaceURI,[...e.attributes].map(a=>[a.name,a.namespaceURI,a.value]).sort()]:['text',owner,e.nodeValue,null,[]]);
 if(e.nodeType===1&&!(e.namespaceURI==='http://www.w3.org/1999/xhtml'&&e.localName==='template')) walk(e,parent);
}};walk(root.content??root,null);return rows;
}'''
records=[]
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=str(chrome),chromium_sandbox=True,args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,service_workers='block')
 pg=c.new_page()
 for i,(ctx,s) in enumerate(cases):
    want=pg.evaluate(JS,[ctx,s])
    probe=subprocess.run([str(binary),'snapshot-fragment','html',ctx],input=s.encode(),stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    if probe.returncode:
       raise RuntimeError(probe.stderr)
    native=json.loads(probe.stdout)
    got=None if 'nodes' not in native else [[r['kind'],r['parent'],r['value'],r['namespace'],sorted([[a['name'], a['namespace'], a['value']] for a in r['attributes']])] for r in native['nodes']]
    records.append({'context':ctx,'source':s,'equal':want==got,'chromium':want,'native':got,'pinned':pinned_ids.get(i)})
 b.close()
print(json.dumps(records,ensure_ascii=False,indent=2))
