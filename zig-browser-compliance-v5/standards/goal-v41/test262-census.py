"""Inventory the complete pinned Test262 Git tree without executing fixtures."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import sys
import yaml

ROOT = next(p for p in Path(__file__).resolve().parents
            if (p/"zig-browser-compliance-v5/standards/wide_js.py").is_file())
sys.path.insert(0, str(ROOT/"zig-browser-compliance-v5/standards"))
from wide_js import META, PIN, all_blobs, inventory


def count_clusters(groups):
    return dict(sorted(groups.items(), key=lambda kv: (-kv[1], kv[0])))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--repo",required=True,type=Path)
    p.add_argument("--output",required=True,type=Path)
    a=p.parse_args()
    paths=inventory(a.repo)
    groups, clusters, flags, feature_tags, includes, bad = (Counter() for _ in range(6))
    features_untagged=files=0
    for name, oid, blob in all_blobs(a.repo,paths):
        if blob is None:
            raise ValueError("Pinned blob unavailable: "+name)
        if "_FIXTURE" in name.rsplit("/",1)[-1]:
            continue
        files+=1
        parts=name.split("/")
        groups["/".join(parts[1:min(len(parts)-1,3)])]+=1
        clusters["/".join(parts[1:min(len(parts)-1,4)])]+=1
        try:
            m=META.search(blob.decode("utf-8"))
            if not m:
                bad["metadata_missing"]+=1
                continue
            meta=yaml.safe_load(m[1])
            if not isinstance(meta,dict):
                raise ValueError("not metadata map")
            modes=meta.get("flags") or []
            flags.update(set(modes) if modes else ["(default)"])
            features=meta.get("features") or []
            if not features:
                features_untagged+=1
            feature_tags.update(set(features))
            include=meta.get("includes") or []
            includes.update(set(include) if include else ["(none)"])
        except (UnicodeError,yaml.YAMLError,TypeError,ValueError):
            bad["metadata_unreadable"]+=1
    assert files==53832 and len(paths)==54126
    out=dict(scope="Whole pinned tree, count unique standalone paths per grouping. Feature/flag counts can overlap; no execution or conformance credit.",
             revision=PIN, tracked=len(paths),standalone=files,support=len(paths)-files,target_10_percent=(files+9)//10,
             manifest_sha256=hashlib.sha256("".join(f"{path}\0{oid}\n" for path,oid in paths).encode()).hexdigest(),
             groups=count_clusters(groups), depth3_clusters=count_clusters(clusters), flags=count_clusters(flags),
             tagged_features=count_clusters(feature_tags), includes=count_clusters(includes),
             features_untagged=features_untagged, metadata_unavailable=count_clusters(bad))
    a.output.write_text(json.dumps(out,indent=2)+"\n")
    print(json.dumps({"standalone":files,"top_clusters":list(out["depth3_clusters"].items())[:30],"metadata_errors":bad}))
if __name__=="__main__":
    main()
