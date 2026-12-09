"""Inventory a pinned Test262 checkout and run every fixture in a closed primitive subset."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from run_test262 import invoke, verify_harness
from chromium_test262 import reference_tests, chromium_identity

PIN = "169bb1606b2fa39589677883e833eb5ebf210cd9"
CHROME = "158.0.8127.107"
META = re.compile(r"/\*---\r?\n([\s\S]*?)\r?\n---\*/")
COMMENT = r"(?P<comment>//[^\r\n\u2028\u2029]*|/\*[\s\S]*?\*/)"
STRING = r"""(?P<string>"(?:[^"\\\r\n]|\\(?:\r\n|[\s\S]))*"|'(?:[^'\\\r\n]|\\(?:\r\n|[\s\S]))*')"""
NUMBER = r"(?P<number>0[xXbBoO][A-Za-z0-9_]+|(?:[0-9][0-9_]*(?:\.[0-9_]*)?|\.[0-9_]+)(?:[eE][+-]?[0-9_]+)?)"
TOKEN = re.compile("|".join((r"(?P<space>[\s\ufeff]+)", COMMENT, STRING, NUMBER,
    r"(?P<name>[A-Za-z_$][A-Za-z_$0-9]*)",
    r"(?P<op>===|!==|==|!=|<=|>=|\*\*|>>>|<<|>>|&&|\|\||\?\?|[+\-*/%<>&|^!~?:;(),.=])")))
VALUE = {"false", "true", "null", "undefined", "NaN", "Infinity"}
UNARY = {"+", "-", "!", "~", "void", "typeof"}
BINARY = {"+", "-", "*", "/", "%", "**", "<", "<=", ">", ">=", "==", "!=", "===", "!==",
          "&", "|", "^", "<<", ">>", ">>>", "&&", "||", "??"}
RESERVED = VALUE | UNARY | set("assert globalThis document window self eval Function location constructor prototype __proto__ this new await yield if return throw function class var const let import export arguments async with Number String Boolean Object fetch XMLHttpRequest Worker WebSocket setTimeout process require Reflect Proxy Math Test262Error".split())
PURE_CALLS = {"Number", "String", "Boolean", "parseFloat", "parseInt", "isNaN", "isFinite"}
PURE_MEMBERS = {
    "Number": {"isNaN", "isFinite", "isInteger", "isSafeInteger", "parseInt", "parseFloat"},
    "Object": {"is"},
    "Math": {"abs", "ceil", "floor", "trunc", "round", "sign", "min", "max", "fround", "pow"},
}
PURE_CONSTANTS = {"EPSILON", "MAX_VALUE", "MIN_VALUE", "MAX_SAFE_INTEGER", "MIN_SAFE_INTEGER",
                  "NaN", "POSITIVE_INFINITY", "NEGATIVE_INFINITY"}
RESERVED.update(PURE_CALLS)
TAGS = {"flags", "includes", "negative"}


class Unsupported(ValueError):
    pass


class Grammar:
    """Structural recognizer only: no objects, arbitrary member access or calls."""
    token_pattern = TOKEN
    pure_calls = PURE_CALLS
    pure_members = PURE_MEMBERS
    reserved = RESERVED

    def __init__(self, src):
        self.tokens = []
        self.i = self.calls = 0
        self.names = set()
        p = 0
        while p < len(src):
            m = self.token_pattern.match(src, p)
            if not m:
                raise Unsupported("unsupported_token")
            if m.lastgroup not in ("space", "comment"):
                self.tokens.append((m.lastgroup, m[0]))
                if len(self.tokens) > 768:
                    raise Unsupported("token_budget")
            p = m.end()

    def peek(self):
        return self.tokens[self.i][1] if self.i < len(self.tokens) else ""

    def take(self, text):
        if self.peek() == text:
            self.i += 1
            return True
        return False

    def need(self, text):
        if not self.take(text):
            raise Unsupported("unsupported_structure")

    def name(self):
        if self.i == len(self.tokens) or self.tokens[self.i][0] != "name":
            raise Unsupported("unsupported_structure")
        value = self.peek()
        self.i += 1
        return value

    def atom(self, depth):
        if depth > 32:
            raise Unsupported("nesting_budget")
        if self.peek() in UNARY:
            self.i += 1
            self.atom(depth+1)
        elif self.take("("):
            self.expr(depth+1)
            self.need(")")
        elif self.peek() in self.pure_calls | self.pure_members.keys():
            root = self.name()
            if self.take("."):
                member = self.name()
                if root == "Number" and member in PURE_CONSTANTS:
                    return
                if member not in self.pure_members.get(root, set()):
                    raise Unsupported("nonprimitive_member")
            elif root not in self.pure_calls:
                raise Unsupported("nonprimitive_call")
            self.need("(")
            if not self.take(")"):
                self.expr(depth+1)
                while self.take(","):
                    self.expr(depth+1)
                self.need(")")
        elif self.i < len(self.tokens) and (self.tokens[self.i][0] in {"number","string"}
                                          or self.peek() in VALUE | self.names):
            self.i += 1
        else:
            raise Unsupported("unsupported_expression")

    def expr(self, depth=0):
        self.atom(depth)
        while self.peek() in BINARY:
            self.i += 1
            self.atom(depth)
        if self.take("?"):
            if depth >= 32:
                raise Unsupported("nesting_budget")
            self.expr(depth+1)
            self.need(":")
            self.expr(depth+1)

    def program(self, negative):
        while self.i < len(self.tokens):
            if self.take("assert"):
                self.need(".")
                self.need("sameValue")
                self.need("(")
                self.expr()
                self.need(",")
                self.expr()
                if self.take(","):
                    self.expr()
                self.need(")")
                self.calls += 1
            elif self.take("$DONOTEVALUATE"):
                if not negative:
                    raise Unsupported("unexpected_negative_marker")
                self.need("(")
                self.need(")")
            elif self.peek() in ("var", "let", "const"):
                token = self.name()
                while True:
                    name = self.name()
                    if name in self.reserved or name.startswith("$"):
                        raise Unsupported("reserved_binding")
                    self.names.add(name)
                    if self.take("="):
                        self.expr()
                    elif token == "const":
                        raise Unsupported("unsupported_declaration")
                    if not self.take(","):
                        break
            else:
                self.expr()
            if not self.take(";") and self.i != len(self.tokens):
                raise Unsupported("unsupported_structure")
        if self.calls == 0 and not negative:
            raise Unsupported("no_observable_assertion")
        return self.calls


def classify(data, grammar=Grammar):
    if len(data) > 8192:
        raise Unsupported("source_budget")
    try:
        src = data.decode("utf-8")
    except UnicodeError as exc:
        raise Unsupported("non_utf8") from exc
    m = META.search(src)
    if not m:
        raise Unsupported("no_metadata")
    tags = {}
    for name in TAGS:
        found = re.findall(r"(?m)^"+name+r":[ \t]*([^\n]*)(\n(?:[ \t][^\n]*\n?)*)?",m[1])
        if len(found) > 1:
            raise Unsupported("ambiguous_metadata")
        if found:
            tags[name] = "".join(found[0]).strip()
    if tags.get("includes"):
        raise Unsupported("external_harness")
    flags = tags.get("flags","")
    if flags and not re.fullmatch(r"\[\s*noStrict\s*\]", flags):
        raise Unsupported("unsupported_mode")
    negative = None
    if "negative" in tags:
        phase = re.search(r"(?m)^\s*phase:\s*(\w+)\s*$",tags["negative"])
        kind = re.search(r"(?m)^\s*type:\s*(\w+)\s*$",tags["negative"])
        if (phase and kind and (phase[1],kind[1]) in
                {("parse","SyntaxError"),("runtime","ReferenceError")}):
            negative = [phase[1],kind[1]]
        else:
            raise Unsupported("unsupported_expected_error")
    calls = grammar(src).program(negative)
    return src, calls, negative


def git(repo, *args, **kw):
    return subprocess.run(["git","-C",str(repo),*args],check=True,capture_output=True,**kw).stdout


def inventory(repo):
    if git(repo,"rev-parse","--verify",PIN+"^{commit}").decode().strip() != PIN:
        raise ValueError("Pinned Test262 commit not available.")
    listing = git(repo,"ls-tree","-z","-r",PIN,"--","test")
    paths = []
    for rec in listing.split(b"\0"):
        if not rec:
            continue
        obj, path = rec.split(b"\t",1)
        mode, kind, oid = obj.decode().split()
        if path.endswith(b".js"):
            if kind != "blob" or mode not in ("100644","100755"):
                raise ValueError("Unsupported Test262 inventory entry")
            paths.append((path.decode(),oid))
    if not paths or len(paths) != len({p for p,_ in paths}):
        raise ValueError("Incomplete or duplicate inventory")
    return paths


def all_blobs(repo, paths):
    env = {**os.environ,"GIT_NO_LAZY_FETCH":"1","GIT_TERMINAL_PROMPT":"0"}
    using = ["git","-C",str(repo),"cat-file","--batch"]
    # One bounded local pass; no checkout, hooks, or code from Test262 run here.
    with subprocess.Popen(using,stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env) as proc:
        for path, oid in paths:
            proc.stdin.write(oid.encode()+b"\n")
            proc.stdin.flush()
            head = proc.stdout.readline().decode().split()
            if len(head)==2 and head[1]=="missing":
                yield path,oid,None
                continue
            if len(head)!=3 or head[:2]!=[oid,"blob"]:
                raise ValueError("Broken git object stream")
            size = int(head[2])
            data = proc.stdout.read(size)
            if len(data)!=size or proc.stdout.read(1)!=b"\n":
                raise ValueError("Truncated git object stream")
            if hashlib.sha1(f"blob {size}\0".encode()+data,usedforsecurity=False).hexdigest()!=oid:
                raise ValueError("Git blob hash disagreement")
            yield path,oid,data
        proc.stdin.close()
        if proc.wait(timeout=10)!=0:
            raise ValueError("Unable to read Test262 objects")


def usecase_group(path):
    parts = path.split("/")
    return "/".join(parts[1:3])


def expected_native(result, calls, negative):
    error = result["error_name"]
    if result["assertion_failed"]:
        return "mismatch"
    if negative:
        # The VM's generic unsupported syntax is NOT a SyntaxError match.
        exact = {"SyntaxError": "InvalidSyntax", "ReferenceError": "MissingBinding"}
        if error == exact[negative[1]]:
            return "match"
    elif error is None and result["assertions"] == calls:
        return "match"
    unsupported = {"UnsupportedSyntax","InvalidSyntax","SourceLimit","TokenLimit","DepthLimit","StringLimit",
                   "BindingLimit","HostRejected","InvalidOperands","InvalidNumber","InvalidString","NameLimit"}
    return "engine_gap" if error in unsupported else "mismatch"


def run(args):
    paths = inventory(args.repo)
    if not 0 <= args.shard < args.shards:
        raise ValueError("Invalid shard index")
    root_shards = args.shards
    selected, records = [], []
    reasons = Counter()
    groups = defaultdict(Counter)
    for i,(path,oid,data) in enumerate(all_blobs(args.repo,paths)):
        row = {"path":path,"blob":oid}
        records.append(row)
        group = groups[usecase_group(path)]
        if "_FIXTURE" in path.rsplit("/",1)[-1]:
            row["status"]="support_file"
        elif data is None:
            row["status"]="missing_blob"
        elif i % root_shards != args.shard:
            row["status"]="other_shard"
        else:
            try:
                src,calls,negative=classify(data)
                row["status"]="eligible"
                row["sha256"]=hashlib.sha256(data).hexdigest()
                row["expectation"] = negative or {"assertions":calls}
                selected.append((row,src,calls,negative))
            except Unsupported as exc:
                row["status"]="outside_adapter"
                row["reason"]=str(exc)
                reasons[str(exc)] += 1
        group[row["status"]] += 1
    counts = Counter(row["status"] for row in records)
    binary, exe = None, None
    browser_id = None
    if args.harness:
        binary = str(args.harness.resolve(strict=True))
        verify_harness(binary)
    if args.chromium:
        exe,version,digest=chromium_identity(args.chromium,CHROME)
        browser_id={"version":version,"sha256":digest}
    for start in range(0,len(selected),128):
        batch=selected[start:start+128]
        if exe:
            try:
                chrome=reference_tests(exe,[{"id":row["path"],"source":src} for row,src,_,_ in batch])
            except (ValueError, RuntimeError, OSError, subprocess.SubprocessError):
                chrome=[None]*len(batch)
        else:
            chrome=[None]*len(batch)
        for (row,src,calls,negative),ref in zip(batch,chrome,strict=True):
            if ref is not None:
                expected = (ref["error"] == negative[1] and ref["assertions"] == 0) if negative else (
                    ref["error"] is None and ref["assertions"] == calls)
                row["chromium"]="match" if expected else "mismatch"
                row["chromium_observed"]=ref
            else:
                row["chromium"]="not_run"
            if binary:
                try:
                    native_result=invoke(binary,src.encode())
                    row["zig"]=expected_native(native_result,calls,negative)
                    row["zig_observed"]=native_result
                except (ValueError,RuntimeError,OSError,subprocess.SubprocessError):
                    row["zig"]="not_run"
            else:
                row["zig"]="not_run"
    for engine in ("zig","chromium"):
        for row,_,_,_ in selected:
            groups[usecase_group(row["path"])][engine+"_"+row[engine]]+=1
    result = {
        "suite":"Test262","revision":PIN,"schema":1,"shard":{"index":args.shard,"total":args.shards},
        "scope":"Every pinned test/*.js path recursively; executable subset is automatically restricted to primitive assertions and strict structural grammar. One non-strict script execution per eligible file, no official full harness or full compliance.",
        "counts":dict(sorted(counts.items())),
        "outside_adapter_reasons":dict(sorted(reasons.items())),
        "engine_counts":{engine:dict(sorted(Counter(row[engine] for row,_,_,_ in selected).items())) for engine in ("zig","chromium")},
        "paired_matches":sum(row["zig"]==row["chromium"]=="match" for row,_,_,_ in selected),
        "groups":{k:dict(sorted(v.items())) for k,v in sorted(groups.items())},
        "inventory_path":args.inventory.name if args.inventory else None,
        "inventory_sha256":hashlib.sha256("".join(f"{path}\0{oid}\n" for path,oid in paths).encode()).hexdigest(),
        "browser":browser_id,
    }
    if args.inventory:
        import gzip
        if args.inventory.suffix == ".gz":
            with args.inventory.open("wb") as raw:
                with gzip.GzipFile(filename="",mode="wb",fileobj=raw,mtime=0) as fp:
                    for row in records:
                        fp.write((json.dumps(row,ensure_ascii=False,sort_keys=True)+"\n").encode())
        else:
            with args.inventory.open("w",encoding="utf-8") as fp:
                for row in records:
                    print(json.dumps(row,ensure_ascii=False,sort_keys=True),file=fp)
    result["eligible_cases"]=[row for row,_,_,_ in selected]
    return result


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo",type=Path,required=True)
    parser.add_argument("--harness",type=Path)
    parser.add_argument("--chromium",type=Path)
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--inventory",type=Path,help="Optional JSONL with a disposition for each pinned path")
    parser.add_argument("--shard",type=int,default=0)
    parser.add_argument("--shards",type=int,default=1)
    parser.add_argument("--strict",action="store_true",help="Fail on any gap, skipped test, unavailable reference, or incomplete shard")
    args=parser.parse_args()
    report=run(args)
    args.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    print(json.dumps({k:report[k] for k in ("counts","engine_counts","paired_matches")},sort_keys=True))
    counts=report["counts"]
    if args.strict:
        return int(report["paired_matches"] != sum(counts.values())-counts.get("support_file",0))
    return 0

if __name__=="__main__":
    raise SystemExit(main())
