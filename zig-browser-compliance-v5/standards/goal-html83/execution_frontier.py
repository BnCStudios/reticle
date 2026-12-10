"""Compare reviewed exact execution-dependent tree witnesses only; no native JS emulation."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

PIN = '87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME = 'b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
OLD = 'b62ccc2853cde65730af88a912e5ad34853a186210d00a080d17c66c238ca32f'
CAPABILITIES = {
    'scripted_adoption01.dat:0001': 'parser-time ID mutation before adoption-agency clone',
    'scripted_ark.dat:0001': 'parser-time attribute mutation before formatting-list equivalence and reconstruction',
    'scripted_foster01.dat:0001': 'parser-time detach/reparent table then foster a start tag',
    'scripted_foster01.dat:0002': 'parser-time detach/reparent table then foster character tokens',
    'scripted_webkit01.dat:0001': 'synchronous document.write before the tokenizer resumes',
    'scripted_webkit01.dat:0002': 'nested script construction, synchronous document.write and reentrant parser insertion points',
}
DRIVER = '''
function inspect(document) {
    const rows=[];
    function walk(n, depth) {
        const prefix='| '+' '.repeat(depth);
        if (n.nodeType===10 && !n.publicId && !n.systemId) rows.push(prefix+'<!DOCTYPE '+n.name+'>');
        else if (n.nodeType===1&&n.namespaceURI==='http://www.w3.org/1999/xhtml') {
            rows.push(prefix+'<'+n.localName+'>');
            for (const a of [...n.attributes].sort((x,y)=>x.name<y.name?-1:+(x.name>y.name))) rows.push(prefix+'  '+a.name+'="'+a.value+'"');
            for (const child of n.childNodes) walk(child,depth+2);
        } else if (n.nodeType===3) rows.push(prefix+'"'+n.data+'"');
        else throw Error('outside reviewed witness grammar');
    }
    for (const child of document.childNodes) walk(child,0);
    return rows.join('\\n');
}
Promise.all(inputs.map(([id,source])=>new Promise(resolve=>{
    const frame=document.createElement('iframe');
    frame.sandbox='allow-scripts allow-same-origin';
    frame.onload=()=>{
      const active=inspect(frame.contentDocument);
      const inert=inspect(new DOMParser().parseFromString(source,'text/html'));
      resolve([id,active,inert]);
    };
    frame.srcdoc=source;
    document.body.appendChild(frame);
}))).then(rows=>{
    document.getElementById('proof').textContent=JSON.stringify(rows);
});
'''
def sha(data):
    return hashlib.sha256(data).hexdigest()

def run(args):
    leg=args.ledger.read_bytes()
    assert sha(leg)==OLD
    assert sha(args.chromium.read_bytes())==CHROME
    ledger=json.loads(leg)
    assert ledger['revision']==PIN
    pins=json.loads(args.blobs.read_text())
    src=[]
    expected={}
    for id in CAPABILITIES:
        f,i=id.split(':')
        raw=(args.wpt/f).read_bytes()
        assert hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==pins[f]
        rec=re.split(rb'(?m)^#data\r?\n',raw)[int(i)]
        source=re.split(rb'(?m)^#(?:errors|new-errors|script-on|script-off|document-fragment|document)\s*$',rec,maxsplit=1)[0][:-1]
        assert ledger['uncredited_by_id'][id]=={'disposition':'scripting_enabled_not_scored','source_sha256':sha(source)}
        src.append((id,source.decode()))
        expected[id]=rec.split(b'\n#document\n',1)[1].decode().strip()
    encoded=json.dumps(src,ensure_ascii=True).replace('<','\\u003c')
    # Only the six byte-hashed, explicitly reviewed originals above are evaluated.
    # They cannot start network fetches. The outer driver is authored locally.
    markup=('<!doctype html><meta charset=utf-8>'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; frame-src about:">'
      '<body><pre id=proof></pre><script>const inputs='+encoded+';'+DRIVER+'</script>')
    with TemporaryDirectory(prefix='html83-execution-frontier-') as d:
        box=Path(d)
        path=box/'local.html'
        path.write_text(markup)
        r=subprocess.run([args.chromium,'--headless','--dump-dom','--disable-background-networking','--no-first-run',
            '--host-resolver-rules=MAP * ~NOTFOUND','--virtual-time-budget=2000','--user-data-dir='+str(box/'profile'),path.as_uri()],
            capture_output=True,check=True,timeout=30)
    import html
    m=re.search(r'<pre id="proof">(.*?)</pre>',r.stdout.decode(),re.S)
    assert m and m[1]
    rows=[]
    for id,active,inert in json.loads(html.unescape(m[1])):
        rows.append({'id':id,'requires':CAPABILITIES[id],'active_matches_wpt':active==expected[id],
                     'inert_matches_wpt':inert==expected[id],'wpt_sha256':sha(expected[id].encode()),
                     'active_chromium_sha256':sha(active.encode()),'inert_chromium_sha256':sha(inert.encode())})
    assert len(rows)==6
    args.out.write_text(json.dumps({'reference_only':True,'chromium_sha256':CHROME,'wpt_revision':PIN,'observations':rows},indent=2,sort_keys=True)+'\n')
    print([(r['id'],r['active_matches_wpt'],r['inert_matches_wpt']) for r in rows])
if __name__=='__main__':
    p=argparse.ArgumentParser()
    for name in ('wpt','chromium','ledger','blobs','out'):
        p.add_argument('--'+name, required=True, type=Path)
    run(p.parse_args())
