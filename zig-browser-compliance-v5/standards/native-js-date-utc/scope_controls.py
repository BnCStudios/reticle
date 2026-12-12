"""Prove unadmitted Date selectors do not expose a local clock or parser."""
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--native',required=True)
p.add_argument('--output',required=True)
a=p.parse_args()
fixtures={
 'plain_Date_uses_clock':('Date()','UnsupportedSyntax'),
 'empty_new_Date_uses_clock':('new Date()','UnsupportedSyntax'),
 'Date_now_not_available':('Date.now()','ScriptThrow'),
 'Date_parse_not_available':('Date.parse("2020-01-01T00:00:00Z")','ScriptThrow'),
 'string_construction_not_available':('new Date("2020-01-01T00:00:00Z")','UnsupportedSyntax'),
 'local_component_construction_held':('new Date(2020,0,1)','UnsupportedSyntax'),
 'valid_local_display_not_replaced_by_UTC':('new Date(0).toString()','UnsupportedSyntax'),
 'ambient_local_hours_not_available':('new Date(0).getHours()','UnsupportedSyntax'),
}
result={}
for name,(case,fail) in fixtures.items():
 data=case.encode()
 out=subprocess.run([a.native,'--phase-json'],input=data,capture_output=True,timeout=12,check=True)
 observed=json.loads(out.stdout)
 assert observed=={'error_name':fail,'assertions':0,'assertion_failed':False,'phase':'runtime'} and not out.stderr,(name,observed)
 result[name]={'source_sha256':sha256(data).hexdigest(),'native':observed}
Path(a.output).write_text(json.dumps(result,indent=2)+'\n')
print('All eight clock, local-time and parse boundaries remain unavailable.')
