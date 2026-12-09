"""Census script for pinned Test262 declaration and iteration engine frontiers."""
import argparse
from collections import Counter,defaultdict
import hashlib
import json
from pathlib import Path
import re
import sys
import yaml
HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parent))
from wide_js import inventory, all_blobs, META, PIN

LEXED={
 "for_of":re.compile(rb"\bfor\s*\([^;()\n]{1,200}\bof\b"),
 "for_in":re.compile(rb"\bfor\s*\([^;()\n]{1,200}\bin\b"),
 "for_await":re.compile(rb"\bfor\s+await\s*\("),
 "arrow_token":re.compile(rb"=>"),
 "new_class":re.compile(rb"\bclass\s+(?:[A-Za-z_$][\w$]*\s*)?\{"),
 "spread_rest_token":re.compile(rb"\.\.\."),
 "destructuring_literal_binding":re.compile(rb"\b(?:let|const|var)\s*[\[{]"),
}
FAMILY_PATH={
 "arrow-function":"language/expressions/arrow-function",
 "function-expression":"language/expressions/function",
 "function-declaration":"language/statements/function",
 "let":"language/statements/let",
 "const":"language/statements/const",
 "var":"language/statements/variable",
 "for":"language/statements/for",
 "for-in":"language/statements/for-in",
 "for-of":"language/statements/for-of",
 "for-await-of":"language/statements/for-await-of",
 "while":"language/statements/while",
 "do-while":"language/statements/do-while",
 "class-statement":"language/statements/class",
 "class-expression":"language/expressions/class",
 "array-expression":"language/expressions/array",
 "object-expression":"language/expressions/object",
}
WATCH_FEATURES={"destructuring-binding","destructuring-assignment","rest-parameters","object-rest","object-spread",
 "class","class-fields-public","class-fields-private","class-methods-private","class-static-fields-public",
 "class-static-fields-private","class-static-block","arrow-function","default-parameters","let","const",
 "for-in-order","for-of","for-await-of","arrow-function"}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for n in ("repo","output","prior-ids"):p.add_argument("--"+n,type=Path,required=n!="prior-ids")
    a=p.parse_args()
    prior=set(json.loads(a.prior_ids.read_bytes())) if a.prior_ids else set()
    if a.prior_ids and len(prior)!=3621:raise ValueError("wrong sealed prior")
    files=inventory(a.repo); counts=defaultdict(Counter);tags=defaultdict(Counter);hints=Counter();universe=set()
    for path,oid,raw in all_blobs(a.repo,files):
        if raw is None:raise ValueError("missing Git blob")
        if "_FIXTURE" in path.rsplit("/",1)[1]:continue
        universe.add(path)
        families=[k for k,v in FAMILY_PATH.items() if path.startswith("test/"+v+"/")]
        src=raw.decode("utf-8")
        front=META.search(src)
        if front:
            info=yaml.safe_load(front[1]) or {}
            features=set(info.get("features") or ())
            flags=set(info.get("flags") or ())
            includes=info.get("includes") or ()
            phase=(info.get("negative") or {}).get("phase")
            kinds=["unrun" if path not in prior else "already_verified","negative_"+phase if phase else "positive"]
            if flags & {"async","module","raw"}:kinds.append("special_mode")
            if "generated" in flags:kinds.append("generated")
            if includes:kinds.append("includes")
            if not includes and not flags&{"async","module","raw"}:kinds.append("without_includes_classic")
            for key in features&WATCH_FEATURES:tags[key].update(["tracked",*kinds])
        else:kinds=["frontmatter_missing"]
        for f in families:counts[f].update(["tracked",*kinds])
        if families:
            body=src[front.end():].encode() if front else raw
            for k,pattern in LEXED.items():
                if pattern.search(body):hints[k]+=1
    if len(files)!=54126 or len(universe)!=53832 or not prior<=universe:raise ValueError("invalid pinned inventory")
    report=dict(pin=PIN,tracked=len(files),standalone=len(universe),fixture_support=len(files)-len(universe),
                prior_verified=len(prior),prior_ids_sha256=hashlib.sha256(a.prior_ids.read_bytes()).hexdigest() if a.prior_ids else None,
                family_counts={k:dict(v) for k,v in counts.items()},feature_counts={k:dict(v) for k,v in tags.items()},
                lexical_hints_in_families=dict(hints),
                scope="Exact Git inventory and upstream front matter only, no execution. Lexical hints overlap and are not parser results.")
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(json.dumps({f:v for f,v in report["family_counts"].items()},indent=2))


if __name__=="__main__":main()
