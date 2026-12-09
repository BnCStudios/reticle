"""Compare BigInt width wrapping with independent integer math and Chromium."""
import argparse
import hashlib
import random
from pathlib import Path

from bigint_replay_v17 import native, EXACT_ERRORS
from chromium_test262 import reference_tests, chromium_identity
from wide_css import write_json


def main():
    a=argparse.ArgumentParser(description=__doc__)
    for name in ("chromium", "zig","output"):
        a.add_argument("--"+name,type=Path,required=True)
    args=a.parse_args()
    chrome, version, digest=chromium_identity(args.chromium,"158.0.8127.107")
    zig=args.zig.resolve(strict=True)
    cases=[]
    rng=random.Random(0x32FACE17)
    for i,bits in enumerate([0,1,2,7,8,15,31,32,33,63,64,65,95,127,128,129,255,256,257,511,512,513]):
        for j in range(4):
            magnitude=rng.getrandbits(min(bits+73,700))
            n=-magnitude if j%2 else magnitude
            signed=j>=2
            residue=n%(1<<bits)
            if signed and bits and residue&(1<<(bits-1)):
                residue-=1<<bits
            method="asIntN" if signed else "asUintN"
            cases.append({"id":f"{bits}:{j}", "target":True, "source":f"String(BigInt.{method}({bits}, {n}n))",
                          "expected":{"kind":"string","value":str(residue)}})
    for i,(src,err) in enumerate([
        ("BigInt.asIntN(-1, 3n)","RangeError"),("BigInt.asUintN(Infinity,3n)","RangeError"),
        ("BigInt.asIntN(9007199254740992,3n)","RangeError"),("BigInt.asIntN(1n,3n)","TypeError"),
        ("BigInt.asIntN(24,7)","TypeError"),("BigInt.asUintN(24,undefined)","TypeError"),
    ]):
        cases.append({"id":f"error:{i}","target":True,"source":src,"expected":err})
    rows=[]
    for i in range(0,len(cases),48):
        subset=cases[i:i+48]
        for item,ch in zip(subset,reference_tests(chrome,subset),strict=True):
            got=native(zig,item["source"])
            want=item["expected"]
            if isinstance(want,str):
                passed=ch["error"]==want and got=={"exit":1,"value":None,"error":EXACT_ERRORS[want]}
            else:
                passed=ch["error"] is None and ch.get("value")==want and got=={"exit":0,"value":want,"error":None}
            rows.append({**item,"chromium":ch,"native":got,"match":passed})
    count=sum(r["match"] for r in rows)
    write_json(args.output,{"scope":"Seeded derived BigInt width and index-conversion cases (not Test262).",
        "seed":"0x32FACE17","browser":{"version":version,"sha256":digest},"native_sha256":hashlib.sha256(zig.read_bytes()).hexdigest(),
        "passed":count,"total":len(rows),"failures":[r["id"] for r in rows if not r["match"]],"cases":rows})
    print(f"{count}/{len(rows)} width-control matches")
    return int(count!=len(rows))

if __name__=="__main__":
    raise SystemExit(main())
