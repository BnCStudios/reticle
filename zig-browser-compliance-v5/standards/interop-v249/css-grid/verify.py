import hashlib,json,subprocess,sys
from pathlib import Path
D=Path(__file__).parent
oracle=Path(__file__).with_name('chromium-oracle.json').read_bytes()
assert hashlib.sha256(oracle).hexdigest()=='7aa82243fafa39f2e06dc812c03593a9cf0c5b515ec1c5a79c45eebb24191df5'

def child(d):
 assert d['tag']=='div' and not d['childCount'] and not d['text'].strip()
 o={}
 decls=[(x['property'], x['value']) for x in d['declarations']]
 decls.extend(tuple(map(str.strip,x.split(':',1))) for x in (d['inline'] or "").split(';') if x.strip())
 for k,v in decls:
  if k in ('grid-row','grid-column','grid-area'):
   keys = ['row_start','column_start','row_end','column_end'] if k=='grid-area' else [k[5:]+'_start', k[5:]+'_end']
   vals=[x.strip() for x in v.split('/')]
   assert len(vals)<=len(keys)
   o.update(zip(keys,vals+['auto']*(len(keys)-len(vals))))
  elif k in ('width','height'):o[k]=v
  else:
   assert k in ('grid-row-start','grid-row-end','grid-column-start','grid-column-end'),k
   o[k[5:].replace('-','_')]=v
 return o

def probe(prop,authored,ctx):
 data=subprocess.check_output([D/'probe'],input=b'\0'.join((prop.encode(),authored.encode(),json.dumps(ctx).encode())))
 return json.loads(data)

receipt={}
for name, fixture in json.loads(oracle)['fixtures'].items():
 if 'computed' not in name: continue
 assert fixture['whole_reference_pass']
 results=[]
 for op in fixture['observed']:
  implicit='property' in op
  prop,authored=(op['property'],op['authored']) if implicit else op['args'][:2]
  target=op['witness']['target']
  assert target['tag']=='div' and target['id']=='target' and not target['text'].strip()
  context={
   'setup':target['declarations'],
   'positioned_grid_children':[child(c) for c in op['witness']['children']],
   'inline_history':[{'property':key,'value':value} for key,value in (tuple(map(str.strip,x.split(':',1))) for x in (target['inline'] or "").split(';') if x.strip()) if key!=prop],
  }
  expect=op.get('resolved') or op.get('serialized')
  actual=probe(prop,authored,context)
  passed=(actual['status']=='valid' and actual['supported'] and actual['computed_property_exposed'] and actual['computed']==expect and (implicit or actual['computed_roundtrip']==expect))
  results.append({'authored':authored,'native':actual,'reference':expect,'ctx':context,'passes':passed})
  if not passed: print("MATCH FAILURE",name,authored,json.dumps(actual),expect,file=sys.stderr)
 receipt[name]={'source_sha256':fixture['source_sha256'],'requests':fixture['requests'],'cases':len(results),'passes':sum(x['passes'] for x in results),'results':results}
 print(name,len(results),receipt[name]['passes'])
(D/'wpt.json').write_text(json.dumps(receipt,indent=2)+'\n')
assert sum(r['cases'] for r in receipt.values())==77
assert sum(r['passes'] for r in receipt.values())==77
