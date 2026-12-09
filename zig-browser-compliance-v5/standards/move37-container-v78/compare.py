from pathlib import Path
import hashlib,json
D=Path(__file__).parent
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
d=json.loads((D/'oracle.json').read_bytes())
assert d['zero_resource_attempts'] and d['viewport']==[1280,800]
text=(D/'native.tsv').read_text().splitlines()
rollback=next(x.split() for x in text if x.startswith('rollback '))
lines=[s.split() for s in text if not s.startswith('rollback ')]
assert len(lines)==len(d['revisions'])==6
nodes={1:'outer',2:'outer-target',3:'inner',4:'inner-target',5:'inner-follow'}
meta=[]
for r,s in zip(d['revisions'],lines,strict=True):
 assert len(s)==50
 seq,g,oc,ic,outer_p,inner_p,outer_on,inner_on,work,full,outer_hit,inner_hit,old_hit=map(int,s[:13])
 rgb=s[13]; accepted=int(s[14]); bounds=list(map(int,s[15:35])); colors=list(map(int,s[35:]))
 assert (seq,g)==(r['id'],r['topology_generation'])
 assert [oc,ic]==[r['containers'][c]['content_px64'][0] for c in ('outer','inner')]
 assert (nodes[outer_p],nodes[inner_p])==(r['selected']['outer'],r['selected']['inner'])
 assert [bool(outer_on),bool(inner_on)]==[r['pair_truth'][q] for q in ('outer/route-min-400','inner/route-min-400')]
 assert [nodes[outer_hit],nodes[inner_hit]]==[r['actual_chromium_clicks'][q]['target'] for q in ('outer','inner')]
 assert nodes[old_hit]==r['old_probe_hit']
 assert bool(accepted)==r['revision_guard_control']['accepted']
 assert rgb==r['pixels']['viewport_rgb_sha256']
 for i,key in enumerate(('outer','outer-target','inner','inner-target','inner-follow')):
  if key in ('outer','inner'):
   want=r['containers'][key]['border_rect']
  else:
   n={'outer-target':'outer','inner-target':'inner','inner-follow':'follower'}[key];want=r['subjects'][n]['rect']
   assert 'rgb(%d, %d, %d)'%tuple(colors[i*3:i*3+3])==r['subjects'][n]['color']
  assert bounds[i*4:i*4+4]==want,(i,key,bounds,want)
 assert full==2 and work==(1 if seq in (2,5,6) else 2)
 meta.append(dict(revision=seq,topology=g,worklist_evaluations=work,full_evaluations=full,chosen=[nodes[outer_p],nodes[inner_p]],
  current_targets=[nodes[outer_hit],nodes[inner_hit]],old_point_target=nodes[old_hit],old_revision_accepted=bool(accepted),
  verified_exact_rgb_sha256=rgb,rects_match=True,computed_subject_foregrounds_match=True))
assert rollback[1:]==['1','1','4',meta[0]['verified_exact_rgb_sha256']]
o={'scope':'Authored integer pixel sibling fixture with empty button labels; real Zig cascade/layout and orchestrated worklist, custom opaque rectangular RGB paint. No production integration or text. Suite proves count only for query worklist, not total style/layout/raster work.',
  'fixture_sha256':sha(D/'fixture.html'),'chromium_sha256':d['chromium_sha256'],'oracle_sha256':sha(D/'oracle.json'),
  'native_program_sha256':sha(D/'joined'),'native_rows_sha256':sha(D/'native.tsv'),'native_driver_sha256':sha(D/'joined.zig'),
  'native_source_sha256s':{path:sha(D/path) for path in ('zig-browser-layout/layout.zig','zig-browser-style/src/cascade.zig','stage.zig','container_values.zig','worklist.zig')},
  'revisions':meta,'rollback':dict(before_group_seq=1,retained_frame_seq=1,old_point_target='inner-target',unchanged_pixels=True),
  'size_only_query_evaluations':sum(meta[i]['worklist_evaluations'] for i in (1,4,5)),
  'size_only_full_evaluations':sum(meta[i]['full_evaluations'] for i in (1,4,5))}
(D/'joined-proof.json').write_text(json.dumps(o,indent=2)+'\n')
print('6/6 full viewport RGB, native content sizes, cascade branch, hit bounds and scope changes; verified rollback, resize dependency query evaluations 3 vs 6.')
