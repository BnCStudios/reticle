"""Instrument exact vetted WPT decoder fixtures; score their native codec operations."""
from __future__ import annotations
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

REV='87fa1c988337be8a0629c8f78d7a89c8d29d8c32'
CHROME='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
# All applicable and admitted fixture variants here are ordinary window/reference tests.
SELECTED = {
 'single-byte-decoder.any.js': (['encodings.js','single-byte-decoder.js'],'?TextDecoder'),
 'textdecoder-labels.any.js': (['encodings.js'],''),
 'textdecoder-byte-order-marks.any.js': ([], ''),
 'textdecoder-utf16-surrogates.any.js': ([], ''),
 'textdecoder-fatal.any.js': ([], ''),
 'textdecoder-ignorebom.any.js': ([], ''),
 'textdecoder-eof.any.js': ([], ''),
}
for lo in range(1, 7002, 1000):
 query=f'?{lo}-{lo+999 if lo<7001 else "last"}'
 SELECTED['textdecoder-fatal-single-byte.any.js'+query]=(['common/subset-tests.js'],query)
def sha(b):return hashlib.sha256(b).hexdigest()
def git_blob(b):return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def original(wpt, name, manifest):
 data=(wpt/name).read_bytes()
 assert git_blob(data)==manifest[name]
 return data
class Proof(HTMLParser):
 def __init__(self):
  super().__init__()
  self.text=''
  self.active=False
 def handle_starttag(self,t,attrs):
  if t=='pre' and dict(attrs).get('id')=='result':self.active=True
 def handle_endtag(self,t):
  if t=='pre':self.active=False
 def handle_data(self,s):
  if self.active:self.text+=s

def browser(chrome,wpt,manifest,capture,name):
 support,query=SELECTED[name]
 sources=[original(wpt,n if '/' in n else 'encoding/resources/'+n,manifest) for n in support]
 src=original(wpt,'encoding/'+name.split('?',1)[0],manifest)
 all_scripts=[capture]+sources+[src,b'document.querySelector("#result").textContent=JSON.stringify(results);']
 for js in all_scripts:assert b'</script' not in js.lower()
 # WPT only uses query to select its synchronous TextDecoder branch here.
 prefix=b'<!doctype html><meta charset=utf-8><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'"><pre id=result></pre>'
 with TemporaryDirectory(prefix='wpt-codec-v84-') as td:
  root=Path(td)
  doc=root/'probe.html'
  doc.write_bytes(prefix+b''.join(b'<script>'+js+b'</script>' for js in all_scripts))
  r=subprocess.run([chrome,'--headless','--disable-background-networking','--no-first-run','--disable-sync',
    '--host-resolver-rules=MAP * ~NOTFOUND','--dump-dom','--user-data-dir='+str(root/'profile'),doc.as_uri()+query],
    capture_output=True,check=True,timeout=40)
 parser=Proof()
 parser.feed(r.stdout.decode())
 return name if '?' in name else name+query,sha(src),json.loads(parser.text)

def verdict(binary,item):
 args=[binary]
 if item['op']=='label':
  args+=['charset-label',item['label']]
  data=b''
 else:
  assert not item['stream']
  args+=['charset-decode',item['label'],'keep' if item['ignoreBom'] else 'strip','fatal' if item['fatal'] else 'replace']
  data=bytes(item['bytes'])
 r=subprocess.run(args,input=data,capture_output=True,timeout=12)
 if r.returncode==0:
  key='encoding' if item['op']=='label' else 'text'
  value=json.loads(r.stdout)[key]
  return 'match' if value==item.get('value') and 'exception' not in item else 'mismatch'
 msg=r.stderr.decode()
 if 'UnsupportedEncoding' in msg:return 'unsupported'
 if 'InvalidEncoding' in msg and item.get('exception')=='TypeError':return 'match'
 return 'mismatch'

def evidence(binary, group):
 name,source,records=group
 rows=[]
 for i,r in enumerate(records,1):
  counts=None
  if r['error']:
   result='reference_disagreement'
  elif not r['operations']:
   result='api_property_not_scoped'
  elif any(o.get('stream',False) for o in r['operations']):
   result='streaming_not_scoped'
  else:
   sequence=Counter(verdict(binary,o) for o in r['operations'])
   counts=dict(sequence)
   result='mismatch' if sequence['mismatch'] else 'unsupported' if sequence['unsupported'] else 'pass'
  rows.append({'test':i,'title':r['name'],'assertions':r['assertions'],'results':counts,
               'status':result,'reference_error':r['error'],
               'original_trace_sha256':sha(json.dumps(r,sort_keys=True,ensure_ascii=True).encode())})
 return {'file':name,'source_sha256':source,'records':rows,'summary':dict(Counter(r['status'] for r in rows))}

def main():
 p=argparse.ArgumentParser()
 for n in ('wpt','chromium','native','out'):p.add_argument('--'+n,type=Path,required=True)
 a=p.parse_args()
 assert sha(a.chromium.read_bytes())==CHROME
 local=Path(__file__).resolve().parent
 manifest=json.loads((local/'wpt-blobs.json').read_text())
 capture=(local/'capture.js').read_bytes()
 with ThreadPoolExecutor(4) as pool:
  groups=list(pool.map(lambda n:browser(a.chromium,a.wpt,manifest,capture,n),SELECTED))
 with ThreadPoolExecutor(6) as pool:
  scans=list(pool.map(lambda g:evidence(a.native,g),groups))
 result={'wpt_revision':REV,'chromium_sha256':CHROME,'native_sha256':sha(a.native.read_bytes()),
   'unsupported_aka_not_full_encoding_api':['streaming state','multibyte legacy decoding','TextDecoder JavaScript/WebIDL object properties','worker and XMLHttpRequest profiles'],
   'profiles':scans}
 a.out.write_text(json.dumps(result,sort_keys=True,indent=2)+'\n')
 print([(x['file'],x['summary']) for x in scans])
if __name__=='__main__':main()
