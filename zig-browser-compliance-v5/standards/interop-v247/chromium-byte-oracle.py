#!/usr/bin/env python3
"""Capture raw complete-string behavior in sandboxed pinned Chromium."""
import argparse
from hashlib import sha256
from pathlib import Path
import json
from playwright.sync_api import sync_playwright

def sha(data):return sha256(data).hexdigest()
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('chromium',type=Path)
p.add_argument('out',type=Path)
a=p.parse_args()
a.out.mkdir(parents=True,exist_ok=True)
chrome_sha=sha(a.chromium.read_bytes())
assert chrome_sha=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
data=bytearray()
summary={}
with sync_playwright() as w:
 b=w.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True,
     args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
 c=b.new_context(offline=True,service_workers='block')
 page=c.new_page()
 for mode,name in enumerate(('shift_jis','euc-jp')):
    cases=[b'']+[bytes([i]) for i in range(256)]
    cases.extend(bytes([x,y]) for x in range(256) for y in range(256))
    if mode:cases.extend(bytes([0x8f,x,y]) for x in range(256) for y in range(256))
    start=len(data)
    bad=0
    for i in range(0,len(cases),2048):
      chunk=cases[i:i+2048]
      results=page.evaluate("""([label,cases])=>{
        const d = new TextDecoder(label), f=new TextDecoder(label,{fatal:true});
        return cases.map(xs=>{const bytes=Uint8Array.from(xs); let strict=true;
          try {f.decode(bytes)} catch(e) {if(e.name!=='TypeError')throw e; strict=false}
          return [d.decode(bytes),strict]})}""",[name,[list(r) for r in chunk]])
      for source,(value,strict) in zip(chunk,results,strict=True):
        out=value.encode('utf-8')
        assert len(source)<=3 and len(out)<=9
        data.extend((mode,len(source),len(out),strict,*source,*out))
        bad+=not strict
    summary[name]={'cases':len(cases),'fatal_refusals':bad,'bytes_sha256':sha(data[start:])}
 c.close();b.close()
(a.out/'byte-vectors.bin').write_bytes(data)
(a.out/'reference.json').write_text(json.dumps({'chromium_sha256':chrome_sha,'cases':summary,'vectors_sha256':sha(data)},indent=2)+'\n')
print(json.dumps(summary))
