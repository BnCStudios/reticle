import re,hashlib,json,sys,subprocess
from pathlib import Path
base=Path(sys.argv[1])
tree=Path(sys.argv[2])
ledger=Path(sys.argv[3])
data=json.loads(ledger.read_text())
assert hashlib.sha256(ledger.read_bytes()).hexdigest()=='2b39db3971b759d4d3255bb06e2e4c5d9d389cfca484a21798481ce4b7829e71'
assert subprocess.check_output(['git','-C',tree,'rev-parse','HEAD'],text=True).strip()==data['revision']
f={}
output=[]
for id,fields in data['uncredited_by_id'].items():
 file,n=id.split(':')
 if file not in f:
  raw=(base/file).read_bytes()
  g=hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()
  exact=subprocess.check_output(['git','-C',tree,'rev-parse',data['revision']+':html/syntax/parsing/resources/'+file],text=True).strip()
  assert g==exact
  f[file]=(g,re.split(rb'(?m)^#data\r?\n',raw)[1:])
 g,records=f[file]
 rest=records[int(n)-1]
 if fields['disposition']=='scripting_enabled_not_scored':
  source=re.split(rb'(?m)^#(?:errors|new-errors|script-on|document-fragment|document)\s*$',rest,maxsplit=1)[0]
  source=source[:-1] if source.endswith(b'\n') else source
  print(id, hashlib.sha256(source).hexdigest()==fields['source_sha256'], repr(source)[:245],file=__import__('sys').stderr)
  assert b'\n#script-on' in rest and hashlib.sha256(source).hexdigest()==fields['source_sha256']
  has_script=re.search(rb'<script(?:[\s/>]|$)',source,re.I) is not None
  has_noscript=re.search(rb'<noscript(?:[\s/>]|$)',source,re.I) is not None
  assert has_script!=has_noscript
  output.append(dict(id=id,blob=g,source_sha256=fields['source_sha256'],class_name='active_script_source' if has_script else 'parser_flag_without_script_tag',fragment=b'\n#document-fragment' in rest))
print(json.dumps(dict(source=data['revision'],published_count=data['current_verified'],population=data['population'],remaining=data['remaining'],script_on_rows=output),indent=2))
