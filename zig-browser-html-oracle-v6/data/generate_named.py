"""Regenerate pure Zig named reference data from the pinned WHATWG source."""
import argparse
import hashlib
import json
from pathlib import Path
import re

SHA="d741d877ac77c4194c4ad526b5b4a19aef8dfe411ab840a466891cdbb9f362e6"
HEADER="""// Generated from the WHATWG HTML named character references table.
// https://html.spec.whatwg.org/entities.json
// Source SHA-256: {sha}
// Copyright WHATWG (Apple, Google, Mozilla, Microsoft).
// Source-code incorporation: BSD 3-Clause; see LICENSE-whatwg-html.txt.
// Names omit the common leading ampersand. UTF-8 is encoded as byte escapes.
pub const Entry = struct {{ name: []const u8, value: []const u8 }};
pub const entries = [_]Entry{{
"""

def generate(path):
    raw=path.read_bytes()
    if hashlib.sha256(raw).hexdigest()!=SHA:
        raise ValueError("Unrecognized WHATWG source digest.")
    parsed=json.loads(raw)
    if len(parsed)!=2231:
        raise ValueError("Named reference count changed.")
    rows=[]
    for name,item in sorted(parsed.items()):
        if not re.fullmatch(r"&[A-Za-z0-9]+;?",name) or list(map(ord,item["characters"]))!=item["codepoints"]:
            raise ValueError("Entity escaping or code point metadata disagrees.")
        escaped="".join("\\x%02x"%b for b in item["characters"].encode("utf-8"))
        rows.append(f'    .{{ .name = "{name[1:]}", .value = "{escaped}" }},\n')
    return HEADER.format(sha=SHA)+"".join(rows)+"};\n"

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("input",type=Path,default=Path(__file__).with_name("whatwg-entities.json"),nargs="?")
    p.add_argument("--output",type=Path,required=True)
    a=p.parse_args(); a.output.write_text(generate(a.input),encoding="utf-8")
