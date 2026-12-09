"""Inventory a pinned string-method cohort; run only closed literal assertions."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

HERE=Path(__file__).resolve().parent
sys.path.insert(0,str(HERE.parents[2]/"zig-browser-compliance-v5/standards"))
from run_test262 import invoke,verify_harness
from chromium_test262 import chromium_identity,reference_tests

PIN="169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROME="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
METHODS=set("at charAt charCodeAt codePointAt concat repeat valueOf".split())
NAMES=re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
NUMBER=re.compile(r"(?:0[xX][0-9A-Fa-f]+|0[bB][01]+|0[oO][0-7]+|(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)$")
PART=re.compile(r'''(?P<space>[ \t\r\n\x0c]+)|(?P<comment>//[^\r\n]*|/\*[\s\S]*?\*/)|(?P<string>'(?:[^'\\\r\n]|\\[^\r\n])*'|"(?:[^"\\\r\n]|\\[^\r\n])*")|(?P<number>0[xX][0-9A-Fa-f]+|0[bB][01]+|0[oO][0-7]+|(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)|(?P<name>[A-Za-z_][A-Za-z0-9_]*)|(?P<symbol>[.,+\-();=])''')
PRIMS={"NaN","Infinity","undefined","null","true","false"}

class Closed:
    def __init__(self, source):
        if any(c in source for c in ("\u2028","\u2029","\x00")):raise ValueError("alternate line separator")
        self.t=[]; self.i=0; self.bindings=set()
        self.calls=set(); self.assertions=0
        offset=0
        while offset<len(source):
            m=PART.match(source,offset)
            if not m:raise ValueError("unsupported lexeme")
            offset=m.end()
            if m.lastgroup not in {"space","comment"}:self.t.append((m.lastgroup,m.group()))
        if len(self.t)>900:raise ValueError("token budget")
    def peek(self):
        return self.t[self.i][1] if self.i<len(self.t) else ""
    def take(self,want=None):
        if self.i==len(self.t):raise ValueError("syntax")
        item=self.t[self.i];self.i+=1
        if want is not None and item[1]!=want:raise ValueError("syntax")
        return item
    def expression(self, depth=0):
        if depth>8:raise ValueError("depth")
        typ,x=self.take()
        if x in "+-" and len(x)==1:
            self.expression(depth+1)
            return
        if x=="(":
            self.expression(depth+1);self.take(")")
        elif typ not in {"string","number"} and x not in PRIMS|self.bindings:
            raise ValueError("expression outside lane")
        while self.peek()==".":
            self.take("."); _,meth=self.take()
            if meth not in METHODS:raise ValueError("method outside lane")
            self.calls.add(meth);self.take("(")
            args=0
            if self.peek()!=")":
                while True:
                    args+=1
                    if args>8:raise ValueError("argument budget")
                    self.expression(depth+1)
                    if self.peek()!=",":break
                    self.take(",")
            self.take(")")
    def check(self):
        while self.peek():
            op=self.take()[1]
            if op in {"var","let","const"}:
                typ,name=self.take()
                if typ!="name" or name in self.bindings|PRIMS|METHODS|{"assert","eval","globalThis","String"} or len(name)>24:
                    raise ValueError("unsafe binding")
                self.take("=");self.expression();self.bindings.add(name)
            elif op=="assert":
                self.take(".");self.take("sameValue");self.take("(");self.expression();self.take(",");self.expression()
                if self.peek()==",":
                    self.take(",")
                    if self.take()[0]!="string":raise ValueError("message not literal")
                self.take(")");self.assertions+=1
            else:raise ValueError("statement outside lane")
            self.take(";")
        if not self.calls or self.assertions==0:
            raise ValueError("no relevant checked method")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("repo","harness","chromium","output"):
        p.add_argument("--"+key,required=True,type=Path)
    a=p.parse_args()
    def git(*argv):return subprocess.check_output(["git","-C",str(a.repo),*argv])
    paths=git("ls-tree","-r","--name-only",PIN,*["test/built-ins/String/prototype/"+m for m in sorted(METHODS)]).decode().splitlines()
    count=Counter();cases=[];refs=[];body=[]
    for path in sorted(paths):
        if not path.endswith(".js") or "_FIXTURE" in path:continue
        raw=git("show",PIN+":"+path)
        kind="tested"
        try:
            if len(raw)>7000:raise ValueError("source budget")
            source=raw.decode()
            fm=re.search(r"/\*---([\s\S]+?)---\*/",source)
            if not fm:raise ValueError("metadata")
            meta=fm.group(1)
            if re.search(r"^\s*(negative|includes)\s*:",meta,re.M):raise ValueError("special harness or negative semantics")
            flag=re.search(r"^\s*flags:\s*\[([^\]]*)\]",meta,re.M)
            flags=[x.strip() for x in flag.group(1).split(",") if x.strip()] if flag else []
            if any(x not in ("onlyStrict","noStrict") for x in flags):raise ValueError("special mode")
            lane=Closed(source);lane.check()
        except (ValueError,UnicodeDecodeError) as error:
            count[str(error)]+=1;continue
        modes = ("strict",) if "onlyStrict" in flags else ("sloppy",) if "noStrict" in flags else ("sloppy","strict")
        blob=git("rev-parse",PIN+":"+path).decode().strip()
        row={"path":path,"git_blob":blob,"sha256":sha256(raw).hexdigest(),"modes":{}}
        for mode in modes:
            data=(b'"use strict";\n' if mode=="strict" else b"")+raw
            refs.append({"id":path+":"+mode,"source":data.decode()})
            body.append((row,mode,data,lane.assertions))
        cases.append(row)
    verify_harness(str(a.harness.resolve()))
    chrome,version,ch=chromium_identity(a.chromium,"158.0.8127.107")
    assert ch==CHROME
    for (row,mode,raw,n),r in zip(body,reference_tests(chrome,refs),strict=True):
        native=invoke(str(a.harness.resolve()),raw)
        ok=native=={"error_name":None,"assertions":n,"assertion_failed":False} and r["assertions"]==n and r["error"] is None
        row["modes"][mode]={"native":native,"chromium":r,"pass":ok}
    for row in cases:
        row["pass"]=all(m["pass"] for m in row["modes"].values())
    a.output.write_text(json.dumps({"scope":"All files in seven pinned String prototype families inventoried; original bytes and both modes on fully admitted literal assertion files",
        "test262_revision":PIN,"chromium_sha256":ch,"chromium_version":version,"native_harness_sha256":sha256(a.harness.read_bytes()).hexdigest(),
        "identified":len(paths),"attempted":len(cases),"verified_passing":sum(r["pass"] for r in cases),"excluded":dict(count),"files":cases},indent=2)+"\n")
    print(len(paths),len(cases),sum(r["pass"] for r in cases))

if __name__ == "__main__":
    main()
