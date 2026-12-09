"""Smoke the real native and page clients with a 1 MiB POSIX stack."""
import argparse
import hashlib
import json
from pathlib import Path
import resource
import subprocess


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("native","styled","output"):
        p.add_argument("--"+name,type=Path,required=True)
    a=p.parse_args()
    resource.setrlimit(resource.RLIMIT_STACK,(1024*1024,resource.getrlimit(resource.RLIMIT_STACK)[1]))
    def get(exe,args,src):
        proc=subprocess.run([str(exe.resolve(strict=True)),*args],input=src.encode(),capture_output=True,timeout=5,check=True)
        if proc.stderr:
            raise ValueError(proc.stderr)
        return json.loads(proc.stdout)
    assert resource.getrlimit(resource.RLIMIT_STACK)[0]==1024*1024
    value=get(a.native,["eval"],"("*12+"1n<<4095n"+")"*12)
    assert value=={"kind":"bigint","value":str(1<<4095)}
    src="""<p id="label">Start<div><button id="action" data-on-click="dom.setText('label',String(2n**80n));">Go</button></div>"""
    before=get(a.styled,["snapshot","--stable"],src)
    key=before["actions"][0]["key"]
    after=get(a.styled,["snapshot","--stable","--activate","1",key],src)
    assert after["generation"]==2 and after["actions"][0]["key"]==key and after["svg"]!=before["svg"]
    a.output.write_text(json.dumps({"stack_bytes":1024*1024,"native_bits":4096,"native_parenthesis_depth":12,"exact":True,
        "native_sha256":hashlib.sha256(a.native.read_bytes()).hexdigest(),"styled_sha256":hashlib.sha256(a.styled.read_bytes()).hexdigest(),
        "browser_generation":[before["generation"],after["generation"]],"same_action_key":True,"paint_changed":True},indent=2)+"\n")
    print("1 MiB stack: exact 4096-bit native output and stable render action verified")
    return 0


if __name__=="__main__":
    raise SystemExit(main())
