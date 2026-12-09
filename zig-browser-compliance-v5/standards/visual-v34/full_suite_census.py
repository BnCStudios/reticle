"""Inventory every entry in the pinned WPT manifest and standalone Test262 tree."""
import argparse
from collections import Counter, defaultdict
from hashlib import sha256
import json
from pathlib import Path
import subprocess

WPT="87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
MANIFEST="23694d9aff09428cb48cfcdd09f14d228eb2a2c117188c94aacaae13270775a9"
TEST262="169bb1606b2fa39589677883e833eb5ebf210cd9"

def git(directory,*args):
    return subprocess.check_output(["git","-C",str(directory),*args])

def leaves(node, path=()):
    if isinstance(node,list):
        assert path and node and isinstance(node[0],str)
        yield path,node
    else:
        for k,v in sorted(node.items()):
            yield from leaves(v,(*path,k))

def census(groups):
    return {
        "test_paths":sum(v["paths"] for k,v in groups.items() if k!="support"),
        "test_variants":sum(v["variants"] for k,v in groups.items() if k!="support"),
        "support_paths":groups.get("support",{}).get("paths",0),
        "by_kind":groups,
    }

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("manifest","wpt-git","test262","reports","out"):
        p.add_argument("--"+opt,type=Path,required=True)
    a=p.parse_args()
    raw=a.manifest.read_bytes()
    assert sha256(raw).hexdigest()==MANIFEST
    assert git(a.wpt_git,"rev-parse",WPT+"^{commit}").decode().strip()==WPT
    data=json.loads(raw)
    datasets=defaultdict(lambda: defaultdict(lambda:{"paths":0,"variants":0}))
    css_families=defaultdict(lambda: defaultdict(lambda:{"paths":0,"variants":0}))
    html_families=defaultdict(lambda: defaultdict(lambda:{"paths":0,"variants":0}))
    tracked_wpt={part.decode().split("\t",1)[1]:part.decode().split()[2]
                 for part in git(a.wpt_git,"ls-tree","-rz",WPT).split(b"\0") if part}
    missing=[]
    unique_by_kind=defaultdict(set)
    for kind,node in sorted(data["items"].items()):
        for path,row in leaves(node):
            joined="/".join(path)
            if tracked_wpt.get(joined)!=row[0]:
                missing.append((kind,joined))
            if kind!="support":
                for variant in row[1:]:
                    identity=variant[0] or joined
                    assert identity not in unique_by_kind[kind], (kind,identity)
                    unique_by_kind[kind].add(identity)
            segment=path[0] if len(path)>1 else "(root files)"
            buckets=[datasets["(all WPT)"][kind],datasets[segment][kind]]
            if segment=="css":
                buckets.append(css_families[path[1] if len(path)>2 else "(root files)"][kind])
            if segment=="html":
                buckets.append(html_families[path[1] if len(path)>2 else "(root files)"][kind])
            for values in buckets:
                values["paths"]+=1
                values["variants"]+=0 if kind=="support" else len(row)-1
    assert all(kind=="support" and path.startswith("tools/third_party/") for kind,path in missing), missing
    assert git(a.test262,"rev-parse",TEST262+"^{commit}").decode().strip()==TEST262
    raw_test_paths=[v.decode() for v in git(a.test262,"ls-tree","-rz","--name-only",TEST262,"--","test").split(b"\0") if v]
    assert len(set(raw_test_paths))==len(raw_test_paths)
    test_paths=[x for x in raw_test_paths if x.endswith(".js")]
    non_js=[x for x in raw_test_paths if not x.endswith(".js")]
    clean=[x for x in test_paths if not x.endswith("_FIXTURE.js")]
    def report(name): return json.loads((a.reports/name).read_bytes())
    html=report("wide_html_report_v23.json")
    frag=report("html-fragments-v19.json")
    selected=json.loads((a.reports.parent.parent/"zig-browser-html-oracle-v6/tests/selectedcontent-v33.json").read_bytes())
    css=report("integrated-v33/css-all-native.json")
    js=report("integrated-v33/wide-js.json")
    authored={r["id"]:r for r in html["cases"]}
    doc_ids={r["id"] for r in authored.values() if r["status"]=="compared"}
    frag_ids={r["id"] for r in frag["results"] if r["status"]=="compared"}
    selected_ids={r["id"] for r in selected["results"] if "git_blob" in r}
    assert not (doc_ids & frag_ids or doc_ids & selected_ids or frag_ids & selected_ids)
    assert (doc_ids|frag_ids|selected_ids)<=authored.keys()
    assert len(test_paths)==sum(js["counts"].values()) and len(clean)==len(test_paths)-js["counts"]["support_file"]
    assert len(authored)==html["counts"]["upstream_records_in_verified_files"]
    output={
      "scope": "Full pinned manifest inventory, not completeness of specifications; testharness subtests and runtime modes not expanded. HTML directory is only one part of web behavior; DOM is separately listed. Test262 staged cases are included as tracked; support fixtures are excluded from standalone count.",
      "pins":{"wpt":WPT,"wpt_manifest_sha256":MANIFEST,"wpt_manifest_version":data["version"],"test262":TEST262},
      "wpt_git_paths":len(tracked_wpt),"unique_test_ids_by_wpt_kind":{k:len(v) for k,v in sorted(unique_by_kind.items())},"manifest_only_or_different_support_paths":[p for _,p in missing],"wpt":{"manifest_by_directory":{k:census(v) for k,v in sorted(datasets.items())},
         "css_by_directory":{k:census(v) for k,v in sorted(css_families.items())},
         "html_by_directory":{k:census(v) for k,v in sorted(html_families.items())}},
      "html_parser":{"files":html["counts"]["upstream_dat_files"],"records":len(authored),
         "fragment_records":sum(r["fragment"] for r in authored.values()),
         "document_records":sum(not r["fragment"] for r in authored.values()),
         "verified_prior_unique_records":len(doc_ids|frag_ids|selected_ids),
         "uncompared_prior_records":len(authored)-len(doc_ids|frag_ids|selected_ids),
         "previous_lanes":{"document":html["counts"],"fragment":frag["counts"],"selectedcontent":{"compared":len(selected_ids)}}},
      "css_profile_baseline":css["summary"],
      "test262":{"all_test_tree_paths":len(raw_test_paths),"non_javascript_paths":non_js,"tracked_js":len(test_paths),"standalone":len(clean),"support":len(test_paths)-len(clean),
         "standalone_by_directory":dict(sorted(Counter(x.split("/")[1] for x in clean).items())),
         "support_by_directory":dict(sorted(Counter(x.split("/")[1] for x in test_paths if x.endswith("_FIXTURE.js")).items())),
         "baseline_profile_at_revision":{"Counts":js["counts"],"paired":js["paired_matches"]}},
    }
    a.out.write_text(json.dumps(output,indent=2)+"\n")
    for k in ("(all WPT)","html","dom","css"):
        row=output["wpt"]["manifest_by_directory"][k]
        print(k,{x:row[x] for x in ("test_paths","test_variants","support_paths")})
    print("Test262",output["test262"])
if __name__=="__main__":main()
