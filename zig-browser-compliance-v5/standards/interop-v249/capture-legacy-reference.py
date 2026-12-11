#!/usr/bin/env python3
"""Capture complete-input decoder output on pinned offline Chromium."""
import argparse,json
from hashlib import sha256
from pathlib import Path
from playwright.sync_api import sync_playwright

def sha(data):return sha256(data).hexdigest()
def pairs(prefix=b''):
    return [prefix]+[prefix+bytes([i]) for i in range(256)]+[prefix+bytes([x,y]) for x in range(256) for y in range(256)]
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('chrome',type=Path)
p.add_argument('out',type=Path)
a=p.parse_args()
a.out.mkdir(parents=True,exist_ok=True)
pin=sha(a.chrome.read_bytes())
assert pin=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
output=bytearray()
summary={}
cohorts=[
 ('euc-kr','complete-two',b''),('iso-2022-jp','ascii',b''),
 ('iso-2022-jp','roman',b'\x1b(J'),('iso-2022-jp','katakana',b'\x1b(I'),
 ('iso-2022-jp','jis0208',b'\x1b$B'),('iso-2022-jp','escape-start',b'\x1b'),
 ('iso-2022-jp','trailing',b'\x1b$B$'),('iso-2022-jp','roman-after-character',b'\x1b(J\\\x1b'),
]
with sync_playwright() as w:
    b=w.chromium.launch(executable_path=str(a.chrome.resolve(strict=True)),chromium_sandbox=True,
        args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(offline=True,service_workers='block')
    page=c.new_page()
    for cohort,(label,name,prefix) in enumerate(cohorts):
        seq=pairs(prefix)
        if name=='ascii':
            seq.extend(b''.join([x,y]) for x in (b'\x1b(B',b'\x1b(J',b'\x1b(I',b'\x1b$B',b'\x1b$@')
                       for y in (b'\x1b(B',b'\x1b(J',b'\x1b(I',b'\x1b$B',b'\x1b$@'))
        start=len(output); rejects=0
        for i in range(0,len(seq),2048):
            selected=seq[i:i+2048]
            parsed=page.evaluate("""([label,buffers])=>{
              const decode=new TextDecoder(label), strict=new TextDecoder(label,{fatal:true});
              return buffers.map(a=>{const input=Uint8Array.from(a);let valid=true;
                try {strict.decode(input);} catch(e) {if(e.name!=='TypeError')throw e; valid=false;}
                return [decode.decode(input),valid]})
            }""",[label,[list(x) for x in selected]])
            for source,(result,valid) in zip(selected,parsed,strict=True):
                encoded=result.encode('utf-8')
                assert len(source)<=9 and len(encoded)<=24
                output.extend((cohort,len(source),len(encoded),valid,*source,*encoded))
                rejects+=not valid
        summary[name]={'encoding':label,'case_count':len(seq),'fatal_errors':rejects,'segment_sha256':sha(output[start:])}
    c.close()
    b.close()
(a.out/'legacy-vectors.bin').write_bytes(output)
(a.out/'reference.json').write_text(json.dumps({'chromium_sha256':pin,'vector_sha256':sha(output),'cohorts':summary},indent=2)+'\n')
print(json.dumps({k:v['case_count'] for k,v in summary.items()}))
