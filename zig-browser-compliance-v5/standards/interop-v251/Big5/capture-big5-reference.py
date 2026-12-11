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
p.add_argument('--wpt-big5',type=Path,required=True)
a=p.parse_args()
a.out.mkdir(parents=True,exist_ok=True)
pin=sha(a.chrome.read_bytes())
assert pin=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
output=bytearray()
wpt_output=bytearray()
checks={'big5_index.js':'9f51cc172b6f390b7619b8799d493f6ed8bf92e19e247ceb3843285a172b5eb1',
        'big5-decoder.js':'c7dada0582ea0a17779b7ce39a4cd6e16b6d6ae49419e8db41630ae3083e6b62'}
for name,pin_sha in checks.items():
    assert sha((a.wpt_big5/name).read_bytes())==pin_sha
summary={}
cohorts=[('big5','complete-two',b''),('big5','resume-after-lead',b'\x88')]
with sync_playwright() as w:
    b=w.chromium.launch(executable_path=str(a.chrome.resolve(strict=True)),chromium_sandbox=True,
        args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(offline=True,service_workers='block')
    page=c.new_page()
    for filename in checks:
        page.add_script_tag(content=(a.wpt_big5/filename).read_text())
    for cohort,(label,name,prefix) in enumerate(cohorts):
        seq=pairs(prefix)
        start=len(output); rejects=0
        for i in range(0,len(seq),2048):
            selected=seq[i:i+2048]
            reference=page.evaluate("""buffers=>buffers.map(a=>a.length===0 ? "" :
                big5Decoder(a.map(n=>n.toString(16).padStart(2,"0")).join(" ")))""",[list(x) for x in selected])
            parsed=page.evaluate("""([label,buffers])=>{
              const decode=new TextDecoder(label), strict=new TextDecoder(label,{fatal:true});
              return buffers.map(a=>{const input=Uint8Array.from(a);let valid=true;
                try {strict.decode(input);} catch(e) {if(e.name!=='TypeError')throw e; valid=false;}
                return [decode.decode(input),valid]})
            }""",[label,[list(x) for x in selected]])
            for source,(result,valid),spec in zip(selected,parsed,reference,strict=True):
                encoded=result.encode('utf-8')
                assert len(source)<=3 and len(encoded)<=9
                output.extend((cohort,len(source),len(encoded),valid,*source,*encoded))
                rejects+=not valid
                spec_bytes=spec.encode('utf-8')
                # This pinned Big5 index has no assigned U+FFFD; the exact helper emits it on errors.
                wpt_output.extend((cohort,len(source),len(spec_bytes),'\ufffd' not in spec,*source,*spec_bytes))
        summary[name]={'encoding':label,'case_count':len(seq),'fatal_errors':rejects,'segment_sha256':sha(output[start:])}
    c.close()
    b.close()
(a.out/'legacy-vectors.bin').write_bytes(output)
(a.out/'wpt-vectors.bin').write_bytes(wpt_output)
(a.out/'reference.json').write_text(json.dumps({'chromium_sha256':pin,'chromium_vector_sha256':sha(output),'wpt_vector_sha256':sha(wpt_output),'wpt_reference_files':checks,'cohorts':summary},indent=2)+'\n')
print(json.dumps({k:v['case_count'] for k,v in summary.items()}))
