#!/usr/bin/env python3
"""Census exact Grid reftest pairs linking pinned grid.css; no CSS score or native admission."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys
from urllib.parse import urljoin, urlsplit

P = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("expansion", P / "original-static-expanded.py")
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
m, wpt = h.m, h.wpt
GRID_PATH = "/css/support/grid.css"
AHEM_PATH = "/fonts/ahem.css"
GRID_BLOB = "4007ebba43631ad69dafe6cf3dae74481ab219af"
GRID_SHA = "b2f35862e7b8fa9dcae8f4f8d25add78d93f3e7993e08a4337030a4dd2d4425e"
mixed = h.HT


def local_support(document, href):
    incoming = urlsplit(href)
    if incoming.scheme or incoming.netloc or incoming.query or incoming.fragment or "\\" in href:
        return None
    return urljoin("/" + document, href)


class StaticGridHTML(wpt.StaticHTML):
    def __init__(self, path):
        super().__init__()
        self.document = path
        self.stylesheets = set()
        self.classes = set()

    def handle_starttag(self, tag, attrs):
        v = dict(attrs)
        self.classes.update((v.get("class") or "").split())
        if tag == "link" and (v.get("rel") or "").lower() == "stylesheet":
            resolved = local_support(self.document, v.get("href") or "")
            # Admission here is for closed inventory only, not Zig or live browser execution.
            if resolved not in {GRID_PATH, AHEM_PATH}:
                self.deny("nonpinned_stylesheet")
                return
            if (len(v) != len(attrs) or v.get("media") not in {None,"all","screen"}
                    or v.get("type") not in {None,"text/css"}
                    or not v.keys() <= {"rel", "href", "type", "media"}):
                self.deny("unsupported_style_link")
                return
            self.stylesheets.add(resolved)
            return
        super().handle_starttag(tag, attrs)


def inspect(path, raw):
    p = StaticGridHTML(path)
    if len(raw) > wpt.MAX_SOURCE or b"\0" in raw:
        p.deny("source_limits")
        return p
    try:
        p.feed(raw.decode("utf-8", "strict"))
        p.close()
    except (UnicodeError, ValueError, AssertionError):
        p.deny("not_safe_utf8_html")
    return p


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", type=Path, required=True)
    a = ap.parse_args()
    sys.path.insert(0,str(m.SOURCE/"tools"))
    import localpaths
    from manifest.sourcefile import SourceFile
    blobs=wpt.git_blobs(m.GIT)
    grid=wpt.verified_bytes(m.SOURCE/GRID_PATH[1:],blobs[GRID_PATH[1:]])
    assert blobs[GRID_PATH[1:]][1] == GRID_BLOB
    assert hashlib.sha256(grid).hexdigest() == GRID_SHA
    grid_rules=set(re.findall(rb"\.([A-Za-z]\w+)\s*\{", grid))
    assert len(grid_rules)>40
    grid_rules={r.decode() for r in grid_rules}
    inv=m.helper.pin(m.INVENTORY,blobs)
    typ={r["path"]:r["type"] for r in inv["files"]}
    found=[]
    dispositions=Counter()
    usages=Counter()
    scanned=0
    for path in sorted(typ):
        if typ[path]!="reftest" or not path.startswith("css/css-grid/") or not mixed.search(path):
            continue
        scanned+=1
        raw=wpt.verified_bytes(m.SOURCE/path,blobs[path])
        if b"grid.css" not in raw:continue
        test=inspect(path,raw)
        if GRID_PATH not in test.stylesheets:continue
        r={"test":path,"test_blob":blobs[path][1],"test_sha256":m.sha(raw),
           "grid_classes_in_test":sorted(grid_rules & test.classes)}
        found.append(r)
        def deny(reason):
            r["disposition"]=reason
            dispositions[reason]+=1
        if test.rejected:
            deny("test_"+test.rejected)
            continue
        if h.SPECIAL.search(path) or path+".headers" in blobs:
            deny("custom_test_headers_or_harness")
            continue
        kind, rows=SourceFile(str(m.SOURCE),path,"/",hash=blobs[path][1],contents=raw).manifest_items()
        rows=list(rows)
        if kind!="reftest" or len(rows)!=1 or rows[0].url!="/"+path or rows[0].to_json()[-1]:
            deny("nonordinary_original_variant")
            continue
        refs=list(rows[0].references)
        if len(refs)!=1 or refs[0][1] not in {"==","!="}:
            deny("not_one_original_reference")
            continue
        ref=wpt.source_path(refs[0][0])
        if typ.get(ref)!="support" or ref==path or not mixed.search(ref):
            deny("nonleaf_or_nonhtml_reference")
            continue
        if h.SPECIAL.search(ref) or ref+".headers" in blobs:
            deny("custom_reference_headers_or_harness")
            continue
        ref_raw=wpt.verified_bytes(m.SOURCE/ref,blobs[ref])
        ref_check=inspect(ref,ref_raw)
        if ref_check.rejected:
            deny("reference_"+ref_check.rejected)
            continue
        routes=test.stylesheets|ref_check.stylesheets
        r.update(url="/"+path, reference=ref, operator=refs[0][1],
                 reference_blob=blobs[ref][1],reference_sha256=m.sha(ref_raw),
                 required_local_stylesheets=sorted(routes),
                 grid_classes_in_reference=sorted(grid_rules & ref_check.classes))
        usages.update(grid_rules & (test.classes|ref_check.classes))
        deny("closed_grid_and_ahem" if AHEM_PATH in routes else "closed_grid_only")
    result={"revision":wpt.REVISION,"inventory_sha256":m.helper.PIN,"denominator":40514,
            "resource":{"route":GRID_PATH,"git_blob":GRID_BLOB,"sha256":GRID_SHA,"bytes":len(grid)},
            "scanned_static_html_grid_original_sources":scanned,"tagged_stylesheet_links":len(found),
            "status":"inventory_only_not_counted","dispositions":dispositions,
            "approved_fixture_class_frequency":usages,"rows":found}
    a.output.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
    print(json.dumps({k:v for k,v in result.items() if k!="rows"},indent=2))


if __name__ == "__main__":
    main()
