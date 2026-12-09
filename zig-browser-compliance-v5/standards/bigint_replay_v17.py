"""Recheck the sealed independent BigInt corpus in Chromium and the native CLI."""
from collections import Counter
from pathlib import Path
import argparse
import hashlib
import json
import subprocess

from chromium_test262 import chromium_identity, reference_tests
from wide_css import write_json

BASELINE = "c736d617a2900b8451530549525363c1e9822f58ca348904ab2710639dae45c9"
VER = "158.0.8127.107"
EXACT_ERRORS = {"TypeError": "zig-js-core: BigIntTypeError", "RangeError": "zig-js-core: BigIntRangeError"}


def native(exe, source):
    result = subprocess.run([str(exe), "eval"], input=source.encode(), capture_output=True, timeout=3)
    if result.returncode < 0 or len(result.stdout) > 6000 or len(result.stderr) > 300:
        raise ValueError("Unexpected native error or output boundary.")
    return {
        "exit":result.returncode,
        "value":json.loads(result.stdout) if result.returncode == 0 else None,
        "error":result.stderr.decode().strip() if result.returncode else None,
    }


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("baseline","chromium","zig","output"):
        parser.add_argument("--"+name,type=Path,required=True)
    args=parser.parse_args()
    source=args.baseline.read_bytes()
    if hashlib.sha256(source).hexdigest()!=BASELINE:
        raise ValueError("BigInt holdout input changed after the baseline was fixed.")
    old=json.loads(source)
    exe, version, digest=chromium_identity(args.chromium, VER)
    if old["browser"]!={"version":version,"sha256":digest}:
        raise ValueError("Chromium build changed.")
    vm=args.zig.resolve(strict=True)
    cases=old["cases"]
    if len(cases)!=175 or len({row["id"] for row in cases})!=175:
        raise ValueError("BigInt holdout missing or duplicate.")
    result=[]
    for offset in range(0,len(cases),75):
        block=cases[offset:offset+75]
        for prior,chrome in zip(block,reference_tests(exe,block),strict=True):
            if prior["chromium"]!=chrome or not prior["agreed"]:
                raise ValueError("Reference observation changed.")
            zig=native(vm,prior["source"])
            expected=prior["expected"]
            pass_=zig==({"exit":1,"value":None,"error":EXACT_ERRORS[expected]}
                        if isinstance(expected,str) else {"exit":0,"value":expected,"error":None})
            result.append({"id":prior["id"],"category":prior["category"],"native":zig,"match":pass_})
    count=Counter(r["category"] for r in result if r["match"])
    proof={"baseline_sha256":BASELINE,"browser":old["browser"],"native_sha256":hashlib.sha256(vm.read_bytes()).hexdigest(),
           "scope":"Independent authored and seeded BigInt controls, not upstream conformance.",
           "passed":sum(count.values()),"total":len(result),"categories_passed":dict(count),
           "failures":[r["id"] for r in result if not r["match"]],"cases":result}
    write_json(args.output,proof)
    print({k:proof[k] for k in ("passed","total","failures","categories_passed")},flush=True)
    return int(proof["passed"]!=proof["total"])


if __name__=="__main__":
    raise SystemExit(main())
