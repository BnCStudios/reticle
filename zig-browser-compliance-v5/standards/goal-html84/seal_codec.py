"""Seal exact full codec results with stable per-profile trace digests."""
from collections import Counter
from copy import deepcopy
import hashlib, json, sys
from pathlib import Path

def sha(x):return hashlib.sha256(x).hexdigest()

def seal(data):
    full=json.loads(data)
    grouped=[]
    total=Counter()
    for group0 in full['profiles']:
        group=deepcopy(group0)
        records=group.pop('records')
        counted=Counter(x['status'] for x in records)
        assert counted==group['summary']
        total.update(counted)
        group['exact_ordered_records_sha256']=sha(json.dumps(records,sort_keys=True).encode())
        group['count']=len(records)
        group['first_name']=records[0]['title']
        group['last_name']=records[-1]['title']
        group['other_than_pass']=[x for x in records if x['status']!='pass']
        grouped.append(group)
    result={k:v for k,v in full.items() if k!='profiles'}
    result.update(profiles=grouped,total=dict(total),denominator=sum(total.values()),full_result_sha256=sha(data))
    return result

if __name__=='__main__':
    p,q=map(Path,sys.argv[1:])
    q.write_text(json.dumps(seal(p.read_bytes()),sort_keys=True,indent=2)+'\n')
