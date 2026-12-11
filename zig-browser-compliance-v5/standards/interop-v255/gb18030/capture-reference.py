#!/usr/bin/env python3
"""Run original WHATWG encoding WPT helpers and fixed two-byte Chromium oracle."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import struct
from playwright.sync_api import sync_playwright

CHROMIUM='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
PINS={
    'gb18030/gb18030-decoder.any.js':'c7871d3d6fcf91b59519ae299ca620d912760f4d47d4656026f73d4a207ec11d',
    'gb18030/resources/ranges.js':'8b730dc548944e5923e9e94e5ea2dc2730a6d0f0de65c638c0c700f6a9d0af1a',
    'gbk/gbk-decoder.any.js':'8ba750a62001e502135fdec8698e45744838bb1ff3008ac3e49f86fbcf8b4dbf',
}

def digest(b):
    return sha256(b).hexdigest()

def pin(path, expected):
    body=path.read_bytes()
    if digest(body)!=expected:
        raise SystemExit(f'Unexpected digest: {path.name}')
    return body.decode('utf-8')

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--chromium',type=Path,required=True)
    p.add_argument('--wpt',type=Path,required=True,help='Pinned legacy-mb-schinese directory')
    p.add_argument('--out',type=Path,required=True)
    a=p.parse_args()
    browser_path=a.chromium.resolve(strict=True)
    assert digest(browser_path.read_bytes())==CHROMIUM
    js={k:pin(a.wpt/k,v) for k,v in PINS.items()}
    a.out.mkdir(exist_ok=False)
    sections={}
    with sync_playwright() as service:
        with service.chromium.launch(executable_path=str(browser_path),chromium_sandbox=True,
                                       args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND']) as chrome:
            context=chrome.new_context(offline=True,service_workers='block')
            page=context.new_page()
            for sink, pieces in [
                ('gb18030-original',['gb18030/resources/ranges.js','gb18030/gb18030-decoder.any.js']),
                ('gbk-original',['gbk/gbk-decoder.any.js']),
            ]:
                body='\n'.join(js[n] for n in pieces)
                # Preserve originals unchanged. A tiny recording testharness
                # materializes each expected and actual TextDecoder assertion.
                checks=page.evaluate('''source=>{
                    const Native=globalThis.TextDecoder;
                    const results=[];
                    let current='',last=null;
                    function test(run,name){current=name;last=null;run()}
                    function assert_equals(actual,want){
                      if (!last) throw Error('Missing decoder call');
                      const asText=v=>typeof v==='number'?String.fromCodePoint(v):v;
                      results.push({...last,name:current,expected:asText(want),
                                    chromium_result:asText(actual),chromium_pass:actual===want});
                    }
                    class TextDecoder {
                      constructor(label){ this.label=label;this.native=new Native(label) }
                      decode(bytes){const output=this.native.decode(bytes);
                        last={label:this.label,input:[...bytes],full_output:output}; return output}
                    }
                    eval(source);
                    return results;
                }''',body)
                assert checks and all(x['label'].lower() in ('gb18030','gbk') for x in checks)
                sections[sink]={'assertions':len(checks),'chromium_failures':sum(not r['chromium_pass'] for r in checks),
                                'records_file':sink+'.json'}
                (a.out/(sink+'.json')).write_text(json.dumps(checks,ensure_ascii=True,separators=(',',':'))+'\n')
            for encoding in ('gb18030','gbk'):
                pairs=page.evaluate('''encoding=>{
                    const d=new TextDecoder(encoding),u=new Uint8Array(2),out=[];
                    for(let p=0;p<23940;p++){
                      u[0]=(p/190|0)+129;
                      let j=p%190;u[1]=j+(j<63?64:65);
                      const s=d.decode(u),cp=s.codePointAt(0);
                      if (s!==String.fromCodePoint(cp)) throw Error('non-scalar pair');
                      out.push(cp);
                    }
                    return out;
                }''',encoding)
                wire=struct.pack('<23940I',*pairs)
                path=encoding+'-pairs.u32'
                (a.out/path).write_bytes(wire)
                sections[encoding+'-dense-pairs']={'cases':len(pairs),'file':path,'sha256':digest(wire)}
            page.close()
            context.close()
    (a.out/'summary.json').write_text(json.dumps({'chromium_sha256':CHROMIUM,'wpt_sha256':PINS,'sections':sections},indent=2)+'\n')

if __name__=='__main__':
    main()
