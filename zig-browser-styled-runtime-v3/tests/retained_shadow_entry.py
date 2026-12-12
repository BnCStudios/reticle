"""Verify exterior-pair publication through the shipping signed geometry path."""
from pathlib import Path
import argparse,hashlib,json,subprocess
args=argparse.ArgumentParser(description=__doc__);args.add_argument('binary',type=Path);binary=args.parse_args().binary.resolve(strict=True)
flags=["snapshot","--viewport","800","600","--certify-static","--standards-body-flow","--static-xhtml"]
sha=lambda x:hashlib.sha256(x).hexdigest()
def run(block,shadow):
    declaration='--s:0 16px 32px -16px rgba(0,0,0,.1),0 0 0 1px rgba(0,0,0,.1);box-shadow:var(--s);' if shadow else ''
    css='body{margin:0}.paint{width:20px;height:20px;background:green}.gap{height:'+str(block)+'px}.subject{width:50px;height:50px;background:white;'+declaration+'}'
    html=('<?xml version="1.0" encoding="UTF-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><style><![CDATA['+css+']]></style></head><body><div class="paint"/><div class="gap"/><div class="subject"/></body></html>').encode()
    done=subprocess.run([binary,*flags],input=html,capture_output=True,timeout=15)
    payload=json.loads(done.stdout) if done.stdout else None
    record=dict(input=sha(html),exit=done.returncode,bytes=len(done.stdout),output=sha(done.stdout),stderr=done.stderr.decode())
    if payload:
        record['svg']=sha(payload['svg'].encode())
        record['metadata_keys']=list(payload)
        record["body_geometry"]=payload.get("body_geometry")
        record['render_dimensions']={k:v for k,v in payload.items() if isinstance(v,(int,float,bool))}
        assert '<rect' in payload['svg']
    return record
result={'binary':sha(binary.read_bytes()),'outside':run(1000,True),'visible':run(30,True),'outside_control_no_shadow':run(1000,False),'visible_control_no_shadow':run(30,False),'caster_outside_shadow_near_view':run(590,True)}
assert result['outside']['exit']==result['outside_control_no_shadow']['exit']==result['visible_control_no_shadow']['exit']==0
assert result['outside']['svg']==result['outside_control_no_shadow']['svg']
assert result["outside"]["body_geometry"]==result["outside_control_no_shadow"]["body_geometry"]
for k in ('visible','caster_outside_shadow_near_view'):
    x=result[k]
    assert x['bytes']==0 and x['exit']==1 and 'UnprovedExteriorPairPaint' in x['stderr']
print(json.dumps(result,indent=2))
