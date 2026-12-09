#!/usr/bin/env python3
"""Replay untouched pinned positioned tests through the sealed static test adapter."""
import re
from pathlib import Path
from runpy import run_path
import sys
base=Path(__file__).resolve().parent
census=base/'zig-browser-compliance-v5/standards/goal-css56/original-census.py'
if not census.is_file():
    census=base.parent/'goal-css56/original-census.py'
# Use the shared adapter verbatim, interposing only a preflight selection;
# endpoint validation, reference execution, and credit rules are unchanged.
module=run_path(str(census))
main=module['main']
build=main.__globals__['build_catalog']
pattern=re.compile(rb'position\s*:\s*(?:absolute|relative)\b',re.I)
def positioned_only(x,workspace):
    blobs, rows, refusals=build(x,workspace)
    matches=[r for r in rows if r['group']=='css/css-position' or r["test"].startswith(("css/CSS2/positioning/", "css/CSS2/abspos/", "css/CSS2/zindex/", "css/CSS2/borders/", "css/CSS2/margin-padding-clear/"))]
    return blobs,matches,refusals
main.__globals__['build_catalog']=positioned_only
if __name__=='__main__':
    if '--catalog' in sys.argv:
        raise SystemExit('This runner filters the upstream catalog directly; omit --catalog.')
    main()
