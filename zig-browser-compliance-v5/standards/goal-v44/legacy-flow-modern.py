"""Exact modern assert fixtures in the bounded classic switch/try/loop profile."""
import importlib.util
import json
from pathlib import Path
import re
import sys

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("flow_v44",HERE/"legacy-flow.py")
flow=importlib.util.module_from_spec(spec);spec.loader.exec_module(flow)
legacy=flow.legacy
base=flow.base
Refusal=base.Refusal


class Modern(flow.ConstantLoops):
    def statement(self,top,depth):
        if self.peek()=="assert":
            if depth>24:raise Refusal("statement_depth")
            self.cost[self.scopes[-1]]+=1
            return self.assertion()
        return super().statement(top,depth)

    def program(self):
        count,_=flow.BaseClosed.program(self)
        if not self.flow_witness or self.guards:raise Refusal("not_modern_flow")
        self.tags.add("reference-observed-assert-count")
        return count,sorted(self.tags)


def classify(raw,*_):
    if not re.search(rb"\b(?:switch\s*\(|try\s*\{|while\s*\(|do\s*\{)",raw) or b"assert" not in raw or b"Test262Error" in raw:
        raise Refusal("not_modern_flow_candidate")
    original=base.Closed
    try:
        base.Closed=Modern
        source,expectation,modes,tags=base.classify(raw,extra_asserts=True)
    finally:base.Closed=original
    if not isinstance(expectation,dict):raise Refusal("modern_flow_negatives_excluded")
    return source,expectation,modes,tags


browser=legacy.browser

def measure(exe,cases,helper):
    # Original Test262 assert calls execute in both engines. The positive count
    # observed in Chromium is the independent oracle for control-dependent
    # asserts, not a count guessed from AST branches. Neither failure masks nor
    # zero executed assertions qualify for a passing outcome.
    results=browser(exe,cases,helper)
    for row,observation in zip(cases,results,strict=True):
        if "expectation" not in row:continue  # authored legacy harness controls
        n=observation["assertions"]
        if not (observation["entered"] and observation["error"] is None and not observation["assertion_failed"] and n>0):
            n=-1
        row["expectation"]={"assertions":n}
    return results


if __name__=="__main__":
    legacy.classify=classify
    legacy.browser=measure
    legacy.main()
    out=Path(sys.argv[sys.argv.index("--output")+1])
    d=json.loads(out.read_bytes())
    d["classified_profile"]="Exact modern assertions in bounded classic control-flow cases, both required modes; Chromium supplies a positive runtime assertion count rather than counting branches that do not execute"
    out.write_text(json.dumps(d,indent=2,sort_keys=True)+"\n")
