"""Verify enrollment of one authentic script-free upstream reftest; no WPT run."""
import hashlib
from html.parser import HTMLParser
import json
from pathlib import Path

ROOT=Path(__file__).resolve().parent
class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.match = []
    def handle_starttag(self, tag, attrs):
        if tag == "script":
            raise ValueError("script not allowed in this enrollment")
        a=dict(attrs)
        if tag == "link" and a.get("rel") == "match":
            self.match.append(a["href"])

def main():
    manifest=json.loads((ROOT/"wpt_manifest.json").read_bytes())
    base=(ROOT/"fixture/wpt").resolve()
    verified={}
    for row in manifest["files"]:
        file=(base/row["path"]).resolve()
        if not file.is_relative_to(base) or file in verified:
            raise ValueError("invalid pinned file path")
        data=file.read_bytes()
        if hashlib.sha256(data).hexdigest()!=row["sha256"]:
            raise ValueError("pinned hash mismatch")
        verified[file]=data
    test=(base/manifest["test"]).resolve()
    ref=(base/manifest["reference"]).resolve()
    for file in (test,ref):
        parser=Links()
        parser.feed(verified[file].decode())
        if file==test and len(parser.match)==1 and (test.parent/parser.match[0]).resolve()==ref:
            continue
        if file==ref and not parser.match:
            continue
        raise ValueError("unexpected test-reference relationship")
    print(json.dumps({
        "revision":manifest["revision"], "exact_files_verified":len(verified),
        "test":manifest["test"],"reference":manifest["reference"],
        "status":"not_run","reason":"No real browser reftest runner connected; no WPT result."
    },indent=2))
if __name__=="__main__":
    main()
