"""Inventory exact upstream BigInt directories; execute only the audited primitive grammar."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

from wide_js import (
    CHROME, META, NUMBER, PIN, PURE_CALLS, PURE_MEMBERS, RESERVED, TOKEN, Grammar,
    Unsupported, all_blobs, classify, inventory,
)
from test262_modes_v16 import START, run_browser, run_native, status
from chromium_test262 import chromium_identity
from wide_css import write_json

# Prefixed positives are already representable in the old scanner. The
# alternative grammar recognizes decimal BigInt tokens and these exact builtins.
DECIMAL_BIG_ONLY = r"[0-9][0-9_]*n"
EXTENDED_NUMBER = "(?P<number>" + DECIMAL_BIG_ONLY + "|" + NUMBER.removeprefix("(?P<number>")[:-1] + ")"


class BigGrammar(Grammar):
    token_pattern = re.compile(TOKEN.pattern.replace(NUMBER, EXTENDED_NUMBER))
    pure_calls = PURE_CALLS | {"BigInt"}
    pure_members = {**PURE_MEMBERS, "BigInt":{"asIntN", "asUintN"}}
    reserved = RESERVED | {"BigInt"}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for opt in ("repo","chromium","harness","frozen","output"):
        p.add_argument("--"+opt,type=Path,required=True)
    p.add_argument("--strict",action="store_true",help="Fail on a gap in the enrolled modes, not excluded upstream files.")
    args=p.parse_args()
    repo=args.repo.resolve(strict=True)
    all_paths=inventory(repo)
    selectors=("test/built-ins/BigInt/","test/language/literals/bigint/")
    relevant=[(path,oid) for path,oid in all_paths if path.startswith(selectors) and "_FIXTURE" not in Path(path).name]
    frozen=json.loads(args.frozen.read_bytes())
    if (frozen["revision"]!=PIN or len(frozen["eligible_cases"])!=399
            or hashlib.sha256(args.frozen.read_bytes()).hexdigest()!="78783358f5c70d3b402483bc6b1dd87ba9a8fe02fe6a678870a918122bfc070e"):
        raise ValueError("Expected frozen v16 reference enrollment.")
    legacy={r["path"] for r in frozen["eligible_cases"]}
    exe,version,digest=chromium_identity(args.chromium, CHROME)
    if frozen["browser"]!={"version":version,"sha256":digest}:
        raise ValueError("Chromium build changed.")
    vm=args.harness.resolve(strict=True)
    index=[]
    executed=[]
    for path,oid,raw in all_blobs(repo,relevant):
        row={"path":path,"blob":oid,"in_frozen_399":path in legacy}
        if raw is None:
            raise ValueError("Missing upstream BigInt Git blob.")
        try:
            src,n,negative=classify(raw,BigGrammar)
            if START in src or re.search(r"""["']use strict["']""",src):
                raise Unsupported("unsupported_mode_marker")
            frontmatter=META.search(src)[1]
            no_strict=bool(re.search(r"(?m)^flags:[ \t]*\[\s*noStrict\s*\]",frontmatter))
            row.update(status="eligible",sha256=hashlib.sha256(raw).hexdigest())
            for mode in ("non_strict",) if no_strict else ("non_strict","strict"):
                executed.append({**row,"id":f"{path}#{mode}","source":src,"mode":mode,
                                 "expectation":negative or {"assertions":n}})
        except Unsupported as exc:
            row.update(status="outside_adapter",reason=str(exc))
        index.append(row)
    results=[]
    for start in range(0,len(executed),75):
        batch=executed[start:start+75]
        for item,ref in zip(batch,run_browser(exe,batch),strict=True):
            obs=run_native(vm,item)
            results.append({**{k:v for k,v in item.items() if k!="source"},"chromium_observed":ref,
                            "zig_observed":obs,"chromium":status(ref,item["expectation"],False),
                            "zig":status(obs,item["expectation"],True)})
    counts={
        "files":dict(Counter(row["status"] for row in index)),
        "eligible_files_not_in_frozen_399":sum(r["status"]=="eligible" and not r["in_frozen_399"] for r in index),
        "mode_cases":len(results),
        "pairs":sum(r["zig"]==r["chromium"]=="match" for r in results),
        "chromium":dict(Counter(r["chromium"] for r in results)),
        "zig":dict(Counter(r["zig"] for r in results)),
    }
    write_json(args.output,{"scope":"Two pinned Test262 BigInt directories; closed primitive adapter only, counted separately from legacy.",
        "revision":PIN,"browser":frozen["browser"],"directories":selectors,"counts":counts,"inventory":index,"results":results})
    print(json.dumps(counts),flush=True)
    return int(args.strict and counts["pairs"]!=counts["mode_cases"])


if __name__=="__main__":
    raise SystemExit(main())
