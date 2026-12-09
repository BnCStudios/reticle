"""Offline smoke diagnosis; saved HTML stays local and is never browser-executed."""
import argparse
from collections import Counter
from html.parser import HTMLParser
import hashlib
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urljoin, urlsplit

from site_intake_replay_v18 import run
from wide_css import write_json


class StylesheetInventory(HTMLParser):
    """Non-executing tag inventory. Not a browser loading oracle."""

    def __init__(self, document_url):
        super().__init__(convert_charrefs=True)
        self.document_url = document_url
        self.document_origin = self.origin(urlsplit(document_url))
        self.counts = Counter()

    @staticmethod
    def origin(url):
        return (url.scheme, url.hostname, url.port or {"https":443,"http":80}.get(url.scheme))

    def handle_starttag(self, tag, attrs):
        fields = dict(attrs)
        if tag != "link" or "stylesheet" not in (fields.get("rel") or "").lower().split():
            return
        href = fields.get("href")
        self.counts["links"] += 1
        if not href:
            self.counts["no_href"] += 1
            return
        target = urlsplit(urljoin(self.document_url,href))
        self.counts["same_origin" if self.origin(target) == self.document_origin else "cross_origin"] += 1
        for attr in ("integrity","crossorigin","media","disabled"):
            if attr in fields:
                self.counts[attr] += 1
        if target.query:
            self.counts["query"] += 1


def parser(exe, mode, source):
    p = subprocess.run([exe,mode],input=source,capture_output=True,check=True,timeout=10)
    record = json.loads(p.stdout)
    if "parse_error" in record:
        fields = re.fullmatch(
            rb"prefix byte=(\d+) nodes=(\d+) elements=(\d+) text=(\d+) depth=(\d+) widest=(\d+)\n",
            p.stderr)
        counts = dict(zip(("byte","nodes","element","text","depth","widest"),map(int,fields.groups()))) if fields else None
        return {"rejected":record["parse_error"],"prefix":counts}
    counts = Counter()
    children = Counter()
    depth = []
    for n in record["nodes"]:
        parent = n["parent"]
        if parent is not None:
            children[parent] += 1
        counts[n["kind"]] += 1
        depth.append(0 if parent is None else depth[parent]+1)
    return {"kinds":dict(counts),"depth":max(depth,default=0),"widest":max(children.values(),default=0)}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for arg in ("prior","inputs","baseline-zig","zig","probe","output"):
        ap.add_argument("--"+arg,type=Path,required=True)
    a=ap.parse_args()
    prior=json.loads(a.prior.read_bytes())
    by_hash={r["main_html_sha256"]:r for r in prior["results"] if r["after"].get("error")=="NodeLimit"}
    if len(by_hash)!=4:
        raise ValueError("Expected four node-limited saved inputs.")
    rows=[]
    for p in sorted(a.inputs.glob("*.html")):
        raw=p.read_bytes()
        sha=hashlib.sha256(raw).hexdigest()
        if sha not in by_hash:
            continue
        old,new=run(a.baseline_zig.resolve(),raw),run(a.zig.resolve(),raw)
        sampled=parser(a.probe.resolve(),"profile-1024",raw)
        total=parser(a.probe.resolve(),"snapshot-strict",raw)
        if (old.get("error")!="NodeLimit" or sampled["prefix"]["nodes"]!=1024
            or sampled["rejected"]!="NodeLimit" or sum(total["kinds"].values()) > 4096
            or new.get("error")!="UnsupportedExternalStylesheet"):
            raise ValueError(f"Saved diagnostic changed unexpectedly: {p.stem}")
        links = StylesheetInventory(by_hash[sha]["final_url"])
        links.feed(raw.decode("utf-8"))
        rows.append({"fixture":p.stem,"sha256":sha,"bytes":len(raw),
                     "old_desktop":old,"first_exhausted":"source-backed desktop HTML node pool",
                     "old_prefix":sampled["prefix"],"strict_structure":total,
                     "new_desktop":new,"layout_actions":"not reached",
                     "stylesheet_link_inventory":dict(links.counts)})
    if len(rows)!=4 or set(r["sha256"] for r in rows)!=set(by_hash):
        raise ValueError("Some saved diagnostics are unavailable or changed.")
    write_json(a.output,{"scope":"Four immutable saved inputs profiled offline; no live requests, script execution, spec scoring or screenshots.",
                         "probe_sha256":hashlib.sha256(a.probe.read_bytes()).hexdigest(),"rows":rows})
    return 0


if __name__=="__main__":
    raise SystemExit(main())
