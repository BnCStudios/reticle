"""Rebuild pinned test entries and capture scoped parity/standards results."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys

from ratchet import compare, observations

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SUITE = ROOT / "zig-browser-compliance-v5"
STANDARDS = SUITE / "standards"
MODULES = {
    "html": (ROOT / "zig-browser-html-oracle-v6", "zig-html-tree"),
    "css": (ROOT / "zig-browser-css-intake", "zig-css-intake"),
    "js": (ROOT / "zig-browser-js-core-v4", "zig-js-core"),
    "wpt": (ROOT / "zig-browser-styled-runtime-v3", "zig-styled-browser"),
    "test262": (STANDARDS, "zig-test262-subset"),
}

def cmd(argv, cwd, accepted=(0,), env=None):
    r = subprocess.run(argv, cwd=cwd, timeout=220, env=env)
    if r.returncode not in accepted:
        raise RuntimeError(f"{cwd.name}: {Path(argv[0]).name} exited {r.returncode}")
    return r.returncode

def invoke(script, directory, args, report, accepted=(0,)):
    report.unlink(missing_ok=True)
    code = cmd([sys.executable, "-B", script, *map(str, args), "--output", str(report)], directory, accepted)
    return code, json.loads(report.read_bytes())

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("all", "extended", "native", "chromium", "html-attributes", "test262", "wpt", "wpt-tree"))
    parser.add_argument("--zig", type=Path, required=True)
    parser.add_argument("--chromium", default="")
    parser.add_argument("--version", required=True)
    parser.add_argument("--svg-rasterizer", default="")
    parser.add_argument("--strict", action="store_true")
    a = parser.parse_args()
    zig = a.zig.resolve(strict=True)
    out = HERE / "zig-out" / "parity" / a.mode
    out.mkdir(parents=True, exist_ok=True)
    summary = out / "summary.json"
    summary.unlink(missing_ok=True)
    browser = str(Path(a.chromium).resolve()) if a.chromium else None
    plan = {
        "all": ("html", "css", "js", "wpt", "test262"),
        "extended": ("html", "css", "js", "wpt", "test262"),
        "native": ("html", "css", "js", "wpt"),
        "chromium": ("html", "css", "js"),
        "html-attributes": ("html",),
        "test262": ("test262", "js") if browser else ("test262",),
        "wpt": ("wpt",),
        "wpt-tree": ("html",),
    }
    def build(name):
        directory, executable = MODULES[name]
        audit = ["audit"] if a.mode in ("all", "extended", "native") and name != "test262" else []
        # Isolated install prefix: never reuse a sibling's stale executable.
        prefix = out / "installed" / name
        cmd([str(zig), "build", *audit, "--prefix", str(prefix), "-Doptimize=ReleaseSafe", "-j2"], directory)
        # An audit may build an executable for a test without installing it.
        # Always refresh the profile installation, even if a previous binary exists.
        if audit:
            cmd([str(zig), "build", "--prefix", str(prefix), "-Doptimize=ReleaseSafe", "-j2"], directory)
        return name, prefix / "bin" / executable
    with ThreadPoolExecutor(max_workers=2) as pool:
        bins = dict(pool.map(build, plan[a.mode]))
    result = {"schema": 1, "mode": a.mode, "strict": a.strict, "lanes": {}}
    lanes = result["lanes"]
    blocked = False
    mismatches = False
    def skip(name):
        nonlocal blocked
        blocked = True
        lanes[name] = {"status": "not_run", "reason": "Specify the pinned browser with -Dchromium."}
    if a.mode in ("all", "extended", "native"):
        cmd([sys.executable, "-B", "-m", "unittest", "test_chromium_gate", "test_chromium_progress",
             "test_chromium_html_holdout", "test_chromium_css_geometry", "test_runner",
             "test_html_chromium", "test_chromium_html_attributes"], SUITE, env={**os.environ, "ZIG_HTML":str(bins["html"])})
        lanes["native"] = {"status": "pass", "audits": ["html", "css", "js", "styled-runtime"],
                           "scope": "native audits and test-driver unit contracts; not Chromium parity"}
    if a.mode in ("all", "extended", "chromium"):
        if not browser:
            skip("chromium")
        else:
            code,r = invoke("chromium_gate.py", SUITE, ["--chromium",browser,"--expected-version",a.version,
                             "--zig-html",bins["html"],"--zig-css",bins["css"],"--zig-js",bins["js"]],
                             out/"chromium.json", (0,1,2))
            lanes["chromium"] = {"status":r["status"],"counts":r["counts"],"scope":r["scope"],"report":"chromium.json"}
            blocked |= r["counts"]["not_run"] != 0
            mismatches |= r["counts"]["fail"] != 0
    if a.mode in ("all", "extended", "html-attributes"):
        if not browser:
            skip("html_attributes")
        else:
            code,r = invoke("chromium_html_attributes.py", SUITE, ["--chromium",browser,"--zig",bins["html"]],
                            out/"html-attributes.json", (0,1,2))
            lanes["html_attributes"] = {"status":"pass" if code==0 else "incomplete",
                "counts":r["counts"],"scope":r["scope"],"report":"html-attributes.json"}
            # Standalone enrollment is diagnostic unless strict. The full
            # profile treats formerly confirmed paired mismatches as failure.
            blocked |= code != 0
            mismatches |= a.mode in ("all", "extended") and r["counts"]["fail"] != 0
    if a.mode in ("all", "extended", "test262"):
        code,r = invoke("run_test262.py", STANDARDS, ["--harness",bins["test262"]], out/"test262.json", (0,1))
        counts=r["counts"]
        totals=counts.get("pass",0), counts.get("gap",0), counts.get("fail",0)
        lanes["test262"]={"status":"incomplete" if totals[1] or totals[2] else "pass", "counts":counts,
                          "revision":r["revision"],"report":"test262.json","scope":r["scope"]}
        blocked |= totals[0] != len(r["cases"]) or not r["cases"]
        mismatches |= code != 0 or totals[2] != 0
        if browser:
            code,r=invoke("chromium_test262.py", STANDARDS, ["--chromium",browser,"--expected-version",a.version,
                          "--zig",bins["js"]],out/"chromium-test262.json",(0,1))
            lanes["chromium_test262"]={"status":"pass" if code==0 else "mismatch", "report":"chromium-test262.json",
                                      "scope":r["scope"]}
            mismatches |= code != 0
    if a.mode == "wpt-tree":
        cmd([sys.executable, "-B", "-m", "unittest", "test_wpt_tree"], STANDARDS)
        if not browser:
            skip("wpt_tree")
        else:
            code,r=invoke("run_wpt_tree.py",STANDARDS,["--chromium",browser,"--zig",bins["html"]],
                          out/"wpt-tree.json",(0,1,2))
            lanes["wpt_tree"]={"status":{0:"pass",1:"mismatch",2:"incomplete"}[code],
                               "counts":r["counts"],"scope":r["scope"],"report":"wpt-tree.json"}
            blocked |= code == 2 or r["counts"]["out_of_scope"] > 0
            mismatches |= code == 1
    if a.mode in ("all","extended","wpt"):
        if not browser:
            skip("wpt")
        else:
            args = ["--chromium",browser,"--zig",bins["wpt"]]
            if a.svg_rasterizer:
                args += ["--svg-rasterizer",Path(a.svg_rasterizer).resolve(strict=True)]
            code,r=invoke("run_wpt_reftest.py",STANDARDS,args,
                         out/"wpt-reftest.json",(0,1,2))
            native=r["zig"]["pixel_comparison"]
            ready=code==0 and native=="pass" and r["chromium"]["status"]=="pass"
            lanes["wpt"]={"status":"pass" if ready else "incomplete","chromium":r["chromium"]["status"],
                          "zig_pixels":native,"zig_test":r["zig"]["test"]["status"],
                          "report":"wpt-reftest.json","scope":"Pinned reftest; not an official wptrunner result."}
            blocked |= not ready
            mismatches |= code == 1
    if a.mode == "extended":
        cmd([sys.executable, "-B", "-m", "unittest", "test_ratchet"], HERE)
        cmd([sys.executable, "-B", "-m", "unittest", "test_wpt_tree"], STANDARDS)
        if not browser:
            for name in ("wpt_tree", "html_holdout", "css_geometry", "css_sizing", "js_radix"):
                skip(name)
        else:
            baseline = json.loads((HERE / "parity-baseline-v10.json").read_bytes())
            if baseline["schema"] != 1:
                raise ValueError("Unsupported parity baseline schema.")
            for name, script, cwd, args in (
                ("wpt_tree", "run_wpt_tree.py", STANDARDS, ["--zig", bins["html"]]),
                ("html_holdout", "chromium_html_holdout.py", SUITE, [
                    "--baseline", bins["html"], "--candidate", bins["html"],
                    "--baseline-command", "snapshot-strict", "--candidate-command", "snapshot"]),
                ("css_geometry", "chromium_css_geometry.py", SUITE, [
                    "--zig", bins["css"], "--expected-version", a.version]),
            ):
                report = out / (name + ".json")
                _, observed = invoke(script, cwd, ["--chromium", browser, *args], report, (0, 1, 2))
                lane = compare(baseline["lanes"][name], observations(name, observed))
                lanes[name] = {**lane, "scope": observed["scope"], "report": report.name}
                mismatches |= lane["status"] == "mismatch"
                blocked |= lane["status"] == "incomplete"
            code, r = invoke("chromium_css_sizing_v10.py", SUITE,
                             ["--chromium", browser, "--after", bins["css"]], out/"css_sizing.json", (0, 1))
            passes = r["counts"]["after"].get("pass", 0)
            ready = code == 0 and passes == len(r["cases"]) == 15
            lanes["css_sizing"] = {"status":"pass" if ready else "mismatch", "passed":passes,
                                   "total":len(r["cases"]), "scope":r["scope"], "report":"css_sizing.json"}
            mismatches |= not ready
            code, r = invoke("chromium_radix_v10.py", STANDARDS,
                             ["--chromium", browser, "--zig", bins["js"]], out/"js_radix.json", (0, 1))
            ready = code == 0 and r["passed"] == r["total"] == len(r["rows"]) == 192
            lanes["js_radix"] = {"status":"pass" if ready else "mismatch", "passed":r["passed"],
                                "total":r["total"], "scope":"Seeded exact binary64 radix literals", "report":"js_radix.json"}
            mismatches |= not ready
    result["status"] = "mismatch" if mismatches else "incomplete" if blocked else "pass"
    summary.write_text(json.dumps(result,indent=2)+"\n",encoding="utf-8")
    print(json.dumps(result,indent=2),flush=True)
    print(f"Evidence: {summary.relative_to(HERE)}",flush=True)
    return int(mismatches or (a.strict and blocked))

if __name__=="__main__":
    raise SystemExit(main())
