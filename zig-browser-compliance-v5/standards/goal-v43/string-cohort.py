#!/usr/bin/env python3
"""Exact pinned String/UTF-16 whole-file cohort (no ambient calls or skipped assertions)."""
from collections import Counter, defaultdict
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys
import subprocess

STD = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(STD))
spec = importlib.util.spec_from_file_location("closed", STD / "goal-v41/test262-closed.py")
closed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(closed)
from wide_js import PIN, META, inventory, all_blobs
import test262_modes_v16 as phase_bridge
from test262_modes_v16 import START, run_browser, run_native, status, verify_harness
from chromium_test262 import chromium_identity
import yaml

BASE_SHA = "6566fe9af4027dfcce5bf9127d1d220734b020ac233c590a0fb699b02fe628a9"
V42_SHA = "0c3e525481a1443ba464f5637c29925ee02b6a2aaff312c9caa8b28c33c042a0"
FAMILIES = ("test/built-ins/String/", "test/language/literals/string/", "test/language/types/string/",
            "test/language/white-space/", "test/staging/sm/String/")
STA_SHA = "1930c54af79455c484799f43e9a28e2b2f15c40d0917c9941ca54e26db243f35"
METHODS = closed.STRING_METHODS | {
    "at", "charAt", "charCodeAt", "codePointAt", "concat", "repeat", "valueOf", "trimLeft", "trimRight",
}
# Extend only bracket lexing; no computed property lookup outside the postfix below.
closed.LEX = re.compile(closed.LEX.pattern.replace(r"(?P<op>", r"(?P<op>\[|\]|"))


class StringClosed(closed.Closed):
    def __init__(self, source, negative=None, extra_asserts=True):
        super().__init__(source, negative, extra_asserts)
        self.guards = 0

    def statement(self, top, depth):
        if top and not self.negative and self.peek() == "if":
            # Prove one unconditional top-level failure predicate at a time:
            # exactly a conditional throw, no other effects in its failure arm.
            orig = self.i
            self.i += 1
            self.need("(")
            self.expr()
            self.need(")")
            block = self.take("{")
            if self.take("throw"):
                if self.newline():
                    raise closed.Refusal("throw_line_break")
                self.need("new")
                self.need("Test262Error")
                self.need("(")
                if not self.take(")"):
                    self.expr()
                    self.need(")")
                self.semicolon()
                if block:
                    self.need("}")
                if self.peek() == "else":
                    raise closed.Refusal("unproved_legacy_else")
                self.guards += 1
                self.asserts += 1  # structural proof only, subtracted from host count below
                self.tags.add("string-verified-failure-guard")
                return
            self.i = orig
            raise closed.Refusal("unproved_legacy_if")
        return super().statement(top, depth)

    def postfix(self, value, depth):
        self.cost[self.scopes[-1]] += 1
        while self.peek() in (".", "["):
            if self.take("["):
                if value not in ("primitive", "reference"):
                    raise closed.Refusal("unsafe_index_receiver")
                at = self.peek()
                if not re.fullmatch(r'(?:0|[1-9][0-9]{0,5})|"(?:0|[1-9][0-9]{0,5})"|\'(?:0|[1-9][0-9]{0,5})\'', at):
                    raise closed.Refusal("nonliteral_string_index")
                self.i += 1
                self.need("]")
                self.tags.add("string-index")
                value = "primitive"
                continue
            self.need(".")
            name = self.name()
            if name == "length":
                if value not in ("primitive", "reference", "function"):
                    raise closed.Refusal("unsafe_receiver")
                self.tags.add("function-metadata" if value == "function" else "string-property")
            elif value != "function" and name in METHODS:
                self.args(depth+1)
                self.tags.add("string:"+name)
            else:
                raise closed.Refusal("unapproved_member")
            value = "primitive"
        if self.peek() in ("++", "--") and not self.newline():
            if value != "reference" or self.inductor is not None:
                raise closed.Refusal("unsafe_update_target")
            self.i += 1
            self.tags.add("assignment-update")
            value = "primitive"
        return value


def classify(raw):
    if len(raw) > 8150:
        raise closed.Refusal("source_limit")
    try:
        src = raw.decode("utf-8")
        meta = yaml.safe_load(META.search(src)[1])
    except (TypeError, IndexError, UnicodeError, yaml.YAMLError) as err:
        raise closed.Refusal("missing_or_invalid_metadata") from err
    if not isinstance(meta, dict) or meta.get("includes"):
        raise closed.Refusal("external_harness")
    flags = meta.get("flags") or []
    if not isinstance(flags, list) or any(not isinstance(f, str) for f in flags) or len(set(flags)) != len(flags):
        raise closed.Refusal("invalid_flags")
    flags = [f for f in flags if f != "generated"]
    if flags not in ([], ["onlyStrict"], ["noStrict"]):
        raise closed.Refusal("unsupported_mode")
    if START in src or re.search(r"""["']use strict["']""", src):
        raise closed.Refusal("unproved_directive")
    negative = None
    if "negative" in meta:
        n = meta["negative"]
        if not isinstance(n, dict):
            raise closed.Refusal("invalid_negative")
        negative = [n.get("phase"), n.get("type")]
        if negative not in (["parse", "SyntaxError"], ["runtime", "ReferenceError"]):
            raise closed.Refusal("error_outside_lane")
    analyzer = StringClosed(src, negative, extra_asserts=True)
    count, tags = analyzer.program()
    modes = ["strict"] if flags == ["onlyStrict"] else ["non_strict"] if flags == ["noStrict"] else ["non_strict", "strict"]
    return src, negative or {"assertions": count - analyzer.guards}, modes, tags


def digest(data):
    return hashlib.sha256(data).hexdigest()


def pinned(path, sha):
    raw = path.read_bytes()
    if digest(raw) != sha:
        raise ValueError(f"baseline pin mismatch: {path}")
    return json.loads(raw)


def vendor_setup(repo):
    raw = subprocess.check_output(["git","-C",str(repo),"show",PIN+":harness/sta.js"],timeout=5)
    if digest(raw) != STA_SHA:
        raise ValueError("pinned Test262 sta.js differs")
    return raw.decode()


def browser_batch(chrome, batch, setup):
    script = phase_bridge.JAVASCRIPT
    old = 'Object.defineProperty(realm, "$DONOTEVALUATE", {value: () => { throw new realm.Error("Unexpected evaluation"); }});'
    body = json.dumps(setup).replace("<", "\\u003c")
    new = 'const setup=realm.document.createElement("script"); setup.textContent='+body+'; realm.document.body.append(setup);'
    if old not in script:
        raise ValueError("reference bridge changed")
    phase_bridge.JAVASCRIPT = script.replace(old,new).replace(
        'event.error?.name || "UnclassifiedError"',
        '(event.error instanceof realm.Test262Error) ? "Test262Error" : (event.error?.name || "UnclassifiedError")')
    try:
        return run_browser(chrome, batch)
    finally:
        phase_bridge.JAVASCRIPT = script


def controls(chrome,binary,setup):
    probes = [dict(id=f"authored:{mode}:{ok}",mode=mode,ok=ok,
        source='if ("éx".charCodeAt(0) !== '+("233" if ok else "234")+') {throw new Test262Error("guard");}')
        for mode in ("non_strict","strict") for ok in (True,False)]
    reports = []
    for p,ref in zip(probes,browser_batch(chrome,probes,setup),strict=True):
        actual = run_native(binary,p)
        if not (ref["entered"] and ref["assertions"] == actual["assertions"] == 0 and
                (ref["error"],ref["phase"]) == ((None,None) if p["ok"] else ("Test262Error","runtime")) and
                (actual["error_name"],actual["phase"]) == ((None,None) if p["ok"] else ("ScriptThrow","runtime"))):
            raise ValueError(("String guard control did not execute correctly", p, ref, actual))
        reports.append(dict(id=p["id"],native=actual,chromium=ref))
    return reports


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for arg in ("repo", "prior", "v42", "chromium", "harness", "output"):
        ap.add_argument("--"+arg, type=Path, required=True)
    a = ap.parse_args()
    p, v = pinned(a.prior, BASE_SHA), pinned(a.v42, V42_SHA)
    prior = {i for x in p["segments"].values() for i in x} | {i for lane in v["lanes"] for i in lane["files"]}
    if len(prior) != 868 or v["pin"] != p["pin"] or v["pin"] != PIN:
        raise ValueError("wrong union")
    binary = a.harness.resolve(strict=True)
    chrome, version, ch = chromium_identity(a.chromium, closed.CHROMIUM_VERSION)
    if ch != closed.CHROMIUM_SHA:
        raise ValueError("wrong Chromium")
    verify_harness(str(binary))
    setup = vendor_setup(a.repo)
    smoke = controls(chrome,binary,setup)
    scanned = inventory(a.repo)
    if len(scanned) != 54126:
        raise ValueError("standalone pin inventory differs")
    choices = [(p,b) for p,b in scanned if p.startswith(FAMILIES) and not p.endswith("_FIXTURE.js")]
    candidates = [(p,b) for p,b in choices if p not in prior]
    rows, attempted, refused = [], {}, Counter()
    for path, blob, raw in all_blobs(a.repo, candidates):
        if raw is None:
            raise ValueError("missing Git blob")
        try:
            src, expected, modes, tags = classify(raw)
        except closed.Refusal as exc:
            refused[str(exc)] += 1
            continue
        attempted[path] = {"blob":blob, "sha256":digest(raw), "modes":modes, "tags":tags}
        rows.extend(dict(path=path, id=f"{path}#{mode}", mode=mode, source=src, expectation=expected) for mode in modes)
    print("enrolled", len(attempted), "mode pairs", len(rows), "top refusals", refused.most_common(8),flush=True)
    outcomes = defaultdict(list)
    results = []
    for start in range(0, len(rows), 48):
        batch = rows[start:start+48]
        for case, ref in zip(batch, browser_batch(chrome,batch,setup), strict=True):
            native = run_native(binary,case)
            z, c = status(native,case["expectation"],True), status(ref,case["expectation"],False)
            should_enter = not isinstance(case["expectation"],list) or case["expectation"][0] != "parse"
            if ref["entered"] != should_enter:
                c = "entry_phase_mismatch"
            out = {k:v for k,v in case.items() if k != "source"}
            out.update(zig=z,chromium=c,zig_observed=native,chromium_observed=ref)
            results.append(out)
            outcomes[case["path"]].append(out)
    good = sorted(p for p,r in outcomes.items() if len(r) == len(attempted[p]["modes"]) and
                  all(m["zig"] == m["chromium"] == "match" for m in r))
    out = dict(scope="String families only; sealed whole-file classic scripts; both required modes and exact assertion/phase fidelity",
               pin=PIN,browser={"version":version,"sha256":ch},native_sha256=digest(binary.read_bytes()),
               standalone=53832,prior_count=868,prior_excluded=len(choices)-len(candidates),identified=len(choices),
               admitted_files=len(attempted), attempted_modes=len(results), refused=dict(refused),verified_ids=good,controls=smoke,
               verified_all_required_modes=len(good),admitted_details=attempted,results=results)
    a.output.write_text(json.dumps(out,indent=2,sort_keys=True)+"\n")
    print(f"{len(good)} new verified, {len(attempted)} admitted, {len(results)} modes",flush=True)
if __name__ == "__main__":
    main()
