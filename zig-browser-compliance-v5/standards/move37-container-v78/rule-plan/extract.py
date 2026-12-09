"""Recover only two complete unmodified authored groups from exact public assets."""
from pathlib import Path
from hashlib import sha256
import json,sys
if len(sys.argv) != 4:
 raise SystemExit("usage: extract.py OUTPUT_DIRECTORY EXACT_TAILWIND_CSS EXACT_VERCEL_CSS")
out=Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
assets=[
 ('tailwind-group.css',Path(sys.argv[2]), 'c4870da5ca1efe37273ba6a706c47825413c72bc2c9c553623f6f7e56027a40e',463004,463149,b'@container not (min-width:28rem){'),
 ('vercel-group.css',Path(sys.argv[3]),'b5f8065aeaa78b4f891e51fbe07335f41ba4eb43cc4948568bc677965ce4f8a3',631125,631718,b'@container not (min-width:1200px){'),
]
digest=lambda b:sha256(b).hexdigest()
report=[]
for label,path,pin,start,end,prelude in assets:
 raw=path.read_bytes();assert digest(raw)==pin
 picked=raw[start:end]
 assert picked.startswith(prelude) and picked.endswith(b'}')
 (out/label).write_bytes(picked)
 report.append(dict(asset=path.name,asset_sha256=pin,start=start,end=end,sha256=digest(picked),bytes=len(picked),fixture=label))
print(json.dumps(report,indent=2))
