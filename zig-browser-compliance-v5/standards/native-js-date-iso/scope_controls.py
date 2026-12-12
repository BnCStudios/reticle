"""Ensure no date/time input can fall through to locale or current time."""
from hashlib import sha256
from pathlib import Path
import argparse,json,subprocess
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--native',required=True)
p.add_argument('--output',required=True)
a=p.parse_args()
control={
 'no_local_timezone':'Date.parse("1970-01-01T00:00")',
 'invalid_iso_zero_can_mean_legacy':'Date.parse("-000000-01-01")',
 'slashed_locale_format':'Date.parse("01/02/2020")',
 'mail_date_not_implemented':'Date.parse("Thu, 01 Jan 1970 00:00:00 GMT")',
 'trimming_would_change_utc_rule':'Date.parse(" 1970-01-01 ")',
 'compact_offset_outside_scope':'Date.parse("1970-01-01T00:00+1234")',
 'extra_fraction_outside_scope':'Date.parse("1970-01-01T00:01:02.1234Z")',
 'constructor_shares_local_hold':'new Date("1970-01-01T00:00")',
 'ordinary_Date_clock_still_off':'Date()',
 'unqualified_new_Date_clock_still_off':'new Date()',
}
out={}
for name,source in control.items():
 raw=source.encode()
 proc=subprocess.run([a.native,'--phase-json'],input=raw,capture_output=True,timeout=10,check=True)
 result=json.loads(proc.stdout)
 assert result=={'error_name':'UnsupportedSyntax','assertions':0,'assertion_failed':False,'phase':'runtime'}, (name,result)
 assert not proc.stderr
 out[name]={'native':result,'source_sha256':sha256(raw).hexdigest()}
Path(a.output).write_text(json.dumps(out,indent=2)+'\n')
print(f'{len(out)}/{len(control)} out-of-scope paths still refuse, never consult local time.')
