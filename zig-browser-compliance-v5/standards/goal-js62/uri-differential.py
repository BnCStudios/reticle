"""Auxiliary owned Unicode and exception controls; never Test262 score credit."""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import hashlib,json,random,subprocess,sys
root=Path(sys.argv[1]); p=Path(__file__).resolve().parent
sys.path.insert(0,str(root/'zig-browser-compliance-v5/standards'))
from chromium_test262 import reference_tests
chrome=next((root/'chromium-reference-local/browsers').rglob('chrome-headless-shell-linux64/chrome-headless-shell'))
pin='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
assert hashlib.sha256(chrome.read_bytes()).hexdigest()==pin
rng=random.Random(48173)
functions=('encodeURI','encodeURIComponent','decodeURI','decodeURIComponent','escape','unescape')
boundaries=[0,1,9,31,32,33,37,47,63,64,88,90,95,126,127,128,160,255,256,0x7ff,0x800,0xd7ff,0xd800,0xdbff,0xdc00,0xdfff,0xe000,0xfffe,0xffff,0x10000,0x1f600,0x10ffff]
strings=[''.join(map(chr,seq)) for seq in [boundaries[:16],boundaries[16:],boundaries[::-1],list(range(128)),[0xd800,0xdc00],[0xdc00,0xd800],[0x1f41d,0x10ffff]]]
for i in range(25):
 strings.append(''.join(chr(rng.choice(boundaries) if i%2 else rng.randrange(0x110000)) for _ in range(rng.randrange(1,11))))
uris=['%2f%2F%23%3F%E2%82%AC','%00%F4%8F%BF%BF','%c0%AF','%ed%a0%80','%ED%BF%BF','%F4%90%80%80','%','%ff','%E2!%AC','%C2','%uD800%udC01%uFFFF','%u00g1', '%E9','%25%2B','%252E']
probes=[]
expected={}
for fname in functions:
 cases=strings+(uris if fname.startswith('decode') or fname=='unescape' else [])
 for idx, raw in enumerate(cases):
  arg=json.dumps(raw,ensure_ascii=True)
  js=f"let r; try {{ r=JSON.stringify({fname}({arg})); }} catch(e) {{r='!' + e.name;}} r;"
  i=f'{fname}.{idx}'
  probes.append(dict(id=i,target=True,source=js))
  expected[i]=js
ref=[]
for i in range(0,len(probes),55):ref.extend(reference_tests(chrome,probes[i:i+55]))
def run(r):
 assert not r['error'] and r['value']['kind']=='string'
 binary=p/'candidate'
 # The assertion compares JSON::Stringify strings so owned helpers can
 # observe isolated surrogate code units without crossing the UTF-8 edge.
 source=expected[r['id']]+f"\nassert.sameValue(r, {json.dumps(r['value']['value'],ensure_ascii=True)});"
 x=subprocess.run([str(binary),'--phase-json'],input=source.encode(),capture_output=True,check=True,timeout=4)
 verdict=json.loads(x.stdout)
 return dict(id=r['id'],reference=r['value']['value'],zig=verdict,ok=verdict['error_name'] is None and not verdict['assertion_failed'] and verdict['assertions']==1)
with ThreadPoolExecutor(max_workers=2) as w: rows=list(w.map(run,ref))
report=dict(kind='authored-controls-not-WPT-credit',chromium_sha256=pin,native_sha256=hashlib.sha256((p/'candidate').read_bytes()).hexdigest(),cases=len(rows),passed=sum(r['ok'] for r in rows),results=rows)
(p/'uri-differential.json').write_text(json.dumps(report,indent=2)+'\n')
print(report['passed'],report['cases'],[r for r in rows if not r['ok']][:10])
