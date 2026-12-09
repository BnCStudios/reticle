#!/usr/bin/env python3
"""Seal original, disjoint Test262 scopes against the v62 ledger and one exact candidate."""
from collections import defaultdict
import gzip,hashlib,json,re,subprocess,sys
from pathlib import Path
import yaml

def raw(p):return gzip.decompress(p.read_bytes()) if p.suffix=='.gz' else p.read_bytes()
def j(p):return json.loads(raw(p))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()

src,repo,exe,prior=map(lambda p:Path(p).resolve(),sys.argv[1:5])
p=Path(__file__).resolve().parent
pin="169bb1606b2fa39589677883e833eb5ebf210cd9"
ch="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
native=sha(exe)
assert native=="bac863e655d6fd22a5cdb1e88b4509a2bcab105c04b175ce5b136ab8339893a1"
old=j(prior); presha=sha(prior)
assert presha=="08a6a73e30fe6e46b959c4a59210c1ac19e19fc23dd7a28de1310c6a99ebc437"
prior_ids=set(old['verified_paths']); assert len(prior_ids)==old['verified']==6456 and old['revision']==pin and old['chromium_sha256']==ch
profs={n:p/n for n in ('prior-5018.json','prior-v48-added.json.gz','prior-v62-cohorts.json.gz',
'keyed-pinned-replay.json.gz','classic/collection-exact-replay.json.gz','descriptor/collection-property-replay.json.gz')}
a,b,c,k,q,w=(j(x) for x in profs.values())
assert a['native_sha256']==b['native_sha256']==c['native_sha256']==k['binaries']['candidate']==q['native_sha256']==w['native_sha256']==native
assert a['pin']==b['revision']==c['pin']==k['revision']==q['pin']==w['pin']==pin
assert a['chromium_sha256']==k['chromium_sha256']==q['browser']['sha256']==w['browser']['sha256']==ch
assert a['verified']==a['prior_files']==5018 and not a['lost'] and not a['gaps']
assert b['retained_additions']==b['required_additions']==375 and not b['gaps']
assert c['historical_ledger_sha256']==q['prior_ledger_sha256']==w['prior_ledger_sha256']==presha
assert c['retained_uri']==99 and c['retained_closed']==973 and not c['lost'] and not c['gaps']
assert a['verified']-9+b['retained_additions']+c['retained_uri']+c['retained_closed']==len(prior_ids)
new= [set(k['new_both_mode_passes']),set(q['verified_ids']),set(w['verified_ids'])]
assert [len(x) for x in new]==[89,450,89] and not k['baseline_passes'] and not k['lost_both_mode_passes']
assert sum(map(len,new))==len(set.union(*new))==628 and not set.union(*new)&prior_ids
tree=subprocess.check_output(['git','-C',str(repo),'ls-tree','-r',pin,'test'],text=True)
blobs={l.split('\t',1)[1]:l.split()[2] for l in tree.splitlines()}
assert sum(n.endswith('.js') and not n.endswith('_FIXTURE.js') for n in blobs)==53832
assert (prior_ids|set.union(*new))<=blobs.keys()
obs=defaultdict(dict)
for lane,(rows,good) in enumerate(zip([k['results'],q['results'],w['results']],new)):
    for r in rows:
        n=r['path']
        if n not in good:continue
        mode='non_strict' if r['mode']=='sloppy' else r['mode']
        assert mode not in obs[n]
        if lane==0:
            assert r['candidate_match'] and not r['baseline_match'] and not r['candidate']['assertion_failed']
            assert r['candidate']['assertions']==r['reference']['assertions']>0
            assert r['candidate']['error_name']==r['reference']['error']
        else:
            assert r['zig']==r['chromium']=='match' and r['chromium_observed']['entered']
            assert not r['zig_observed']['assertion_failed'] and not r['chromium_observed']['assertion_failed']
            assert r['zig_observed']['assertions']==r['chromium_observed']['assertions']==r['expectation']['assertions']>0
        obs[n][mode]=(lane,r)
assert set(obs)==set.union(*new)
data=subprocess.check_output(['git','-C',str(repo),'cat-file','--batch'],
    input=''.join(blobs[n]+'\n' for n in sorted(obs)).encode())
i=0
for n in sorted(obs):
    j1=data.index(b'\n',i); h,typ,size=data[i:j1].decode().split(); size=int(size)
    body=data[j1+1:j1+1+size];i=j1+size+2
    assert h==blobs[n] and typ=='blob' and data[i-1]==10
    meta=yaml.safe_load(re.search(rb'/\*---(.*?)---\*/',body,re.S)[1])
    flags=set(meta.get('flags') or [])
    modes={'strict'} if 'onlyStrict' in flags else {'non_strict'} if 'noStrict' in flags else {'non_strict','strict'}
    assert set(obs[n])==modes
    for mode,(lane,r) in obs[n].items():
        digest=hashlib.sha256(body).hexdigest()
        if lane==0:assert r['bytes_sha256']==digest
        else:
            detail=(q if lane==1 else w)['admitted_details'][n]
            assert detail['sha256']==digest and detail['blob']==h and set(detail['modes'])==modes
            assert r['includes']==detail['includes']==(meta.get('includes') or [])
assert i==len(data)
assert subprocess.check_output(['git','hash-object',str(src/'zig-browser-js-core-v4/src/vm.zig')],text=True).strip()=='5024da91ef56b9c8e6caa6907de4d0b0ed417917'
credited=sorted(prior_ids|set.union(*new))
out=dict(revision=pin,chromium_sha256=ch,native_test_harness_sha256=native,population=53832,previous=6456,
retained=6456,added=628,new_runtime_passes=89,newly_measured_preexisting=539,verified=len(credited),
pct=100*len(credited)/53832,prior_ledger_sha256=presha,proof_sha256={n:sha(v) for n,v in profs.items()},
scope='Required-mode original standalone Test262 files; not browser Web APIs; no harness self-tests or reference gaps.',
verified_paths=credited)
(p/'release-js-progress.json').write_text(json.dumps(out,indent=2)+'\n')
print({n:v for n,v in out.items() if n!='verified_paths'})
