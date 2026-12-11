#!/usr/bin/env python3
"""Check all malformed ISO-2022-JP differences against unmodified WPT helpers."""
import argparse,json
from hashlib import sha256
from pathlib import Path
from playwright.sync_api import sync_playwright

WPT='encoding/legacy-mb-japanese/iso-2022-jp'
a=argparse.ArgumentParser(description=__doc__)
a.add_argument('chromium',type=Path)
a.add_argument('wpt',type=Path)
a.add_argument('native_log',type=Path)
a.add_argument('out',type=Path)
a=a.parse_args()
def sha(b):return sha256(b).hexdigest()
chrome_hash=sha(a.chromium.read_bytes())
assert chrome_hash=='b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614'
pins={
    'jis0208_index.js':'ed50c9cc0bdfad061b6974e989348b21349e790b6b910a5710f646f063032c36',
    'iso2022jp-decoder.js':'9c72ff7ffe716239e2c7cf7859596060fa5950392daf6ffa2f6b22aa0382582c',
}
sources={}
for n,pin in pins.items():
    raw=(a.wpt/WPT/n).read_bytes()
    assert sha(raw)==pin
    sources[n]=raw.decode('utf-8')
rows=[]
for line in a.native_log.read_text().splitlines():
    if 'DESIGNATION-DIFF ' in line:
        group,source,native,chrome=line.split('DESIGNATION-DIFF ',1)[1].split()
        rows.append(dict(cohort=int(group),source=source,native=native,chromium=chrome))
assert len(rows)==526 and len(set((r['cohort'],r['source']) for r in rows))==len(rows)
with sync_playwright() as pw:
    b=pw.chromium.launch(executable_path=str(a.chromium.resolve(strict=True)),chromium_sandbox=True,
          args=['--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND'])
    c=b.new_context(offline=True,service_workers='block')
    page=c.new_page()
    for native_js in sources.values():page.add_script_tag(content=native_js)
    result=page.evaluate("rows=>rows.map(row=>iso2022jpDecoder(row.match(/../g).join(' ')))",[x['source'] for x in rows])
    c.close();b.close()
for row,expected in zip(rows,result,strict=True):
    row['wpt_reference']=expected.encode('utf-8').hex()
    assert row['wpt_reference']==row['native'],row
    assert row['chromium']!=row['native'],row
a.out.write_text(json.dumps(dict(pinned_wpt_helpers=pins,chromium_harness_sha256=chrome_hash,
    matched_standard_divergences=len(rows),rows=rows),indent=2)+'\n')
print('All 526 Chromium replacement disagreements matched the independent pinned WPT spec helper.')
