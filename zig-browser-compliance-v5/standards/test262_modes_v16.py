"""Phase-checked global scripts in both required modes for the frozen primitive Test262 enrollment."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from wide_js import CHROME, META, PIN, all_blobs, classify, inventory, verify_harness

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity
from css_reference import Output

BASELINE_SHA = "53e727af4cd033487d35b5568789b29cb5d122922962dd5aaaf3d60028ca984e"
START = "__zig_test262_phase_start_v16"
DIRECTIVE = '"use strict";\n'

# A new global script realm for each (fixture, mode), not an eval wrapper.
# The private start marker is inserted immediately after our strict directive.
# Function-body compilation only corroborates pre-execution SyntaxError for
# the closed grammar (no return, super, new.target, imports or exports).
JAVASCRIPT = r"""
const out = rows.map(item => {
  const iframe = document.createElement("iframe");
  document.body.append(iframe);
  const realm = iframe.contentWindow;
  let assertions = 0, assertionsFailed = false, started = false, error = null;
  Object.defineProperty(realm, START, {value: () => { started = true }});
  function check(condition, name) {
    assertions++;
    if (!condition) { assertionsFailed = true; throw new realm.Error(name); }
  }
  Object.defineProperty(realm, "assert", {value: Object.assign(
    value => check(value === true, "assert"),
    {sameValue(a,b) { check(Object.is(a,b), "sameValue"); },
     notSameValue(a,b) { check(!Object.is(a,b), "notSameValue"); }}
  )});
  Object.defineProperty(realm, "$DONOTEVALUATE", {value: () => { throw new realm.Error("Unexpected evaluation"); }});
  realm.addEventListener("error", event => {
    error = event.error?.name || "UnclassifiedError";
    event.preventDefault();
  });
  const source = (item.mode === "strict" ? '"use strict";\n' : '');
  const script = realm.document.createElement("script");
  script.textContent = source + START + "();\n" + item.source;
  realm.document.body.append(script);
  let phase = null;
  if (error !== null) {
    if (started) phase = "runtime";
    else if (error === "SyntaxError") {
      try { realm.Function(source + item.source); }
      catch (e) { if (e instanceof realm.SyntaxError) phase = "parse"; }
    }
    if (phase === null) phase = "unknown_pre_execution";
  }
  iframe.remove();
  return {id:item.id, error, phase, assertions, assertion_failed:assertionsFailed, entered:started};
});
document.querySelector("pre").textContent = JSON.stringify(out);
"""


def sealed(repo, baseline):
    data = baseline.read_bytes()
    if hashlib.sha256(data).hexdigest() != BASELINE_SHA:
        raise ValueError("Wrong Test262 baseline.")
    meta = json.loads(data)
    if meta["revision"] != PIN or len(meta["eligible_cases"]) != 399:
        raise ValueError("Unexpected Test262 enrollment.")
    paths = dict(inventory(repo))
    path_list = [(r["path"],r["blob"]) for r in meta["eligible_cases"]]
    if len(dict(path_list)) != len(path_list) or any(paths.get(path) != blob for path,blob in path_list):
        raise ValueError("Missing, changed or ambiguous fixture paths.")
    for (path,blob,raw), row in zip(all_blobs(repo,path_list), meta["eligible_cases"], strict=True):
        if raw is None or hashlib.sha256(raw).hexdigest() != row["sha256"]:
            raise ValueError("Missing or changed fixture bytes.")
        src,calls,negative = classify(raw)
        if row["expectation"] != (negative or {"assertions":calls}):
            raise ValueError("Expectation differs from frozen enrollment.")
        frontmatter = META.search(src)[1]
        no_strict = bool(re.search(r"(?m)^flags:[ \t]*\[\s*noStrict\s*\]",frontmatter))
        if START in src:
            raise ValueError("Diagnostic marker may not be used by a fixture.")
        # An original strict directive must not become non-strict because the
        # instrumentation prepends a marker. The frozen set has none.
        if re.search(r"""["']use strict["']""",src):
            raise ValueError("Fixture already contains an explicit strict directive.")
        for mode in ("non_strict",) if no_strict else ("non_strict","strict"):
            yield dict(id=f"{path}#{mode}", path=path, blob=blob, sha256=row["sha256"],
                       mode=mode, expectation=negative or {"assertions":calls}, source=src)


def run_browser(exe, fixtures):
    rows = json.dumps([{k:r[k] for k in ("id","mode","source")} for r in fixtures], ensure_ascii=True).replace("<","\\u003c")
    with TemporaryDirectory(prefix="wide-test262-modes-") as temp:
        root=Path(temp)
        page=root/"mode-check.html"
        page.write_text("<!doctype html><meta charset=utf-8>"
            """<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; frame-src 'self' about:"><body>"""
            "<pre id=css-result></pre><script>const rows="+rows+";const START="+json.dumps(START)+";\n"+JAVASCRIPT+"</script>",
            encoding="utf-8")
        p=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking","--disable-sync",
              "--no-first-run","--no-default-browser-check","--host-resolver-rules=MAP * ~NOTFOUND",
              f"--user-data-dir={root/'profile'}",page.as_uri()], capture_output=True, encoding="utf-8",check=True,timeout=45)
    out=Output()
    out.feed(p.stdout)
    observed=json.loads(out.data)
    if [o["id"] for o in observed] != [f["id"] for f in fixtures]:
        raise ValueError("Chromium mode results are incomplete or out of order.")
    return observed


def run_native(exe, item):
    payload = ((DIRECTIVE if item["mode"]=="strict" else "")+item["source"]).encode()
    p=subprocess.run([str(exe),"--phase-json"],input=payload,capture_output=True,timeout=2,
                     env={"LANG":"C", "LC_ALL":"C"})
    if p.returncode or p.stderr or len(p.stdout)>512:
        raise ValueError("Invalid diagnostic native harness response.")
    row=json.loads(p.stdout)
    if (set(row)!={"phase","error_name","assertions","assertion_failed"}
            or row["phase"] not in {None,"parse","setup","runtime"}
            or type(row["assertion_failed"]) is not bool or type(row["assertions"]) is not int
            or not 0 <= row["assertions"] <= 2048):
        raise ValueError("Unexpected native diagnostic response.")
    return row


def status(row, expectation, native):
    phase=row["phase"]
    error=row["error_name" if native else "error"]
    if row["assertion_failed"]:
        return "mismatch"
    if isinstance(expectation,list):
        required_phase, required_error=expectation
        if native:
            required_error={"SyntaxError":"InvalidSyntax","ReferenceError":"MissingBinding"}[required_error]
        if phase==required_phase and error==required_error and row["assertions"]==0:
            return "match"
        if native and error==required_error and phase!=required_phase:
            return "wrong_error_phase"
    elif error is None and phase is None and row["assertions"]==expectation["assertions"]:
        return "match"
    if native and error in {"UnsupportedSyntax","SourceLimit","TokenLimit","DepthLimit","StringLimit",
                            "BindingLimit","HostRejected","InvalidOperands","InvalidNumber","InvalidString","NameLimit","InvalidSyntax"}:
        return "engine_gap"
    return "mismatch"


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("repo","baseline","chromium","harness","output"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--strict",action="store_true",help="Fail unless every enrolled case-mode matches.")
    args=p.parse_args()
    inputs=list(sealed(args.repo.resolve(strict=True),args.baseline))
    exe,version,digest=chromium_identity(args.chromium,CHROME)
    if (version,digest)!=(CHROME,"b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"):
        raise ValueError("Chromium binary pin changed.")
    binary=args.harness.resolve(strict=True)
    verify_harness(str(binary))
    controls=[
        {"id":"authored:nonstrict-octal","mode":"non_strict","source":"assert.sameValue(010, 8);","expectation":{"assertions":1}},
        {"id":"authored:strict-octal","mode":"strict","source":"assert.sameValue(010, 8);","expectation":["parse","SyntaxError"]},
        {"id":"authored:parse-before-execution","mode":"strict","source":"assert.sameValue(1, 1); var for;","expectation":["parse","SyntaxError"]},
        {"id":"authored:runtime-reference","mode":"strict","source":"let v=v;","expectation":["runtime","ReferenceError"]},
    ]
    def paired(fixtures):
        for case,chrome in zip(fixtures,run_browser(exe,fixtures),strict=True):
            native=run_native(binary,case)
            yield {**{k:v for k,v in case.items() if k!="source"},
                   "chromium_observed":chrome,"chromium":status(chrome,case["expectation"],False),
                   "zig_observed":native,"zig":status(native,case["expectation"],True)}
    smoke=list(paired(controls))
    if any(r["chromium"]!="match" or r["zig"]!="match" for r in smoke):
        raise ValueError(f"Phase/mode controls disagree: {smoke}")
    results=[]
    for i in range(0,len(inputs),90):
        results.extend(paired(inputs[i:i+90]))
    def counts(rows):
        return {**{e:dict(Counter(r[e] for r in rows)) for e in ("zig","chromium")},
                "pairs":sum(r["zig"]==r["chromium"]=="match" for r in rows),"case_modes":len(rows)}
    per_mode={m:counts([r for r in results if r["mode"]==m]) for m in ("non_strict","strict")}
    error_phases = {
        m: {phase: counts([r for r in results if r["mode"]==m and
                           isinstance(r["expectation"],list) and r["expectation"][0]==phase])
            for phase in ("parse","runtime")}
        for m in per_mode
    }
    report={"scope":"Frozen closed-grammar Test262 cases in fresh global Chromium script realms and fresh Zig VM states. Strict and non-strict case-modes; not full Test262.",
            "revision":PIN,"baseline_sha256":BASELINE_SHA,"browser":{"version":version,"sha256":digest},
            "counts":per_mode,"expected_error_phases":error_phases,"smoke_controls":smoke,"results":results}
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps(per_mode,sort_keys=True))
    return int(args.strict and any(v["pairs"]!=v["case_modes"] for v in per_mode.values()))


if __name__=="__main__":
    raise SystemExit(main())
