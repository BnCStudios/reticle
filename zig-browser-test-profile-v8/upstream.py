"""Run the broad upstream suite adapters and preserve separate denominators."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys

from upstream_catalog import catalog

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
STANDARDS = ROOT / "zig-browser-compliance-v5" / "standards"


def execute(command, cwd, allowed=(0,), timeout=900):
    result = subprocess.run([str(arg) for arg in command], cwd=cwd, timeout=timeout)
    if result.returncode not in allowed:
        raise RuntimeError(f"{Path(command[0]).name} exited {result.returncode}")
    return result.returncode


def fresh_build(zig, out, pkg, executable):
    prefix = out / "installed" / pkg.name
    execute([zig, "build", "-Doptimize=ReleaseSafe", "-j2", "--prefix", prefix], pkg)
    return prefix / "bin" / executable


def run_json(script, args, output, allowed=(0,), timeout=900):
    output.unlink(missing_ok=True)
    execute([sys.executable, "-B", STANDARDS / script, *args, "--output", output], HERE, allowed, timeout)
    return json.loads(output.read_bytes())


def generated_manifest(source, out):
    manifest = out / "WPT-MANIFEST.json"
    manifest.unlink(missing_ok=True)
    env = {**os.environ, "PYTHONPATH":os.pathsep.join(map(str, [
        source / "tools", source, *(source / "tools" / "third_party" / lib
                                    for lib in ("atomicwrites", "html5lib", "six", "webencodings")),
    ]))}
    subprocess.run([sys.executable, "-B", "-c", "from manifest.update import main; main()",
                    "--tests-root", str(source), "--no-download", "--no-parallel", "--rebuild",
                    "--cache-root", str(out / "wpt-manifest-cache"), "--path", str(manifest)],
                   cwd=source, env=env, timeout=900, check=True)
    return manifest


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("zig", "wpt-git", "wpt-source", "test262", "chromium", "svg-rasterizer"):
        p.add_argument("--" + name, type=Path, required=True)
    p.add_argument("--css-shard", type=int, default=0)
    p.add_argument("--css-shards", type=int, default=32)
    p.add_argument("--css-jobs", type=int, default=4)
    p.add_argument("--official-catalog", action="store_true",
                   help="Generate the full upstream WPT manifest with its pinned tool (inventory only)")
    p.add_argument("--wpt-manifest", type=Path, help="Reuse a whole-tree official manifest; verify all test-source hashes")
    p.add_argument("--baseline",type=Path,help="Compare to immutable wide_*_report.json evidence")
    p.add_argument("--strict", action="store_true")
    a = p.parse_args()
    if not 1 <= a.css_jobs <= 8:
        p.error("CSS jobs must be between 1 and 8.")
    if not 0 <= a.css_shard < a.css_shards:
        p.error("CSS shard index must lie inside the configured shard count.")
    if a.official_catalog and a.wpt_manifest:
        p.error("Choose -Dwpt-catalog=true or -Dwpt-manifest, not both.")
    for key in ("zig", "wpt_git", "wpt_source", "test262", "chromium", "svg_rasterizer"):
        setattr(a, key, getattr(a, key).resolve(strict=True))

    out = HERE / "zig-out" / "upstream" / f"css-{a.css_shard}-of-{a.css_shards}"
    out.mkdir(parents=True, exist_ok=True)
    summary = out / "summary.json"
    summary.unlink(missing_ok=True)
    with ThreadPoolExecutor(max_workers=2) as build:
        html_bin = build.submit(fresh_build, a.zig, out, ROOT/"zig-browser-html-oracle-v6", "zig-html-tree")
        js_bin = build.submit(fresh_build, a.zig, out, STANDARDS, "zig-test262-subset")
        css_bin = build.submit(fresh_build, a.zig, out, ROOT/"zig-browser-styled-runtime-v3", "zig-styled-browser")
    # Keep resource use bounded: CSS itself dispatches its own small browser pool.
    html = run_json("wide_html.py", ["--source",a.wpt_git,"--source-files",a.wpt_source,
                    "--zig",html_bin.result(),"--chromium",a.chromium],out/"html.json",(0,1,2))
    js = run_json("wide_js.py", ["--repo",a.test262,"--harness",js_bin.result(),
                  "--chromium",a.chromium,"--inventory",out/"test262-inventory.jsonl.gz"],out/"js.json")
    css = run_json("wide_css.py", ["--git-tree",a.wpt_git, "--source",a.wpt_source,
                   "--chromium",a.chromium,"--zig",css_bin.result(),"--svg-rasterizer",a.svg_rasterizer,
                   "--shard-count",a.css_shards,"--shard-index",a.css_shard,
                   "--jobs",a.css_jobs,"--inventory-output",out/"css-inventory.json"],out/"css.json", timeout=10800)

    def lane(report, filename):
        return {"revision":(report["revision"] if "revision" in report else report["source_revision"]), "scope":report["scope"],
                "counts":report["counts"], "report":filename}
    # These adapters do not cover all WPT variants, the complete Test262
    # host contract, or every document mode. A verified diagnostic run can
    # complete, but the release signal must not be green.
    missing = (css["counts"].get("chromium", {}).get("error", 0) > 0
               or css["counts"].get("zig", {}).get("error", 0) > 0
               or html["counts"]["files_unavailable"] > 0
               or html["counts"]["files_integrity_or_format_failures"] > 0
               or html["counts"]["eligible"] != html["counts"]["totals_by_disposition"].get("compared", 0)
               or sum(js["engine_counts"].get(engine, {}).get("not_run", 0)
                      for engine in ("zig", "chromium")) > 0)
    results = {
        "schema":1, "status":"execution_error" if missing else "incomplete", "strict":a.strict,
        "scope":"Suite inventory plus scoped execution, not an overall parity percentage.",
        "wpt_tree":lane(html,"html.json"), "wpt_css":lane(css,"css.json"),
        "test262":{**lane(js,"js.json"),"engine_counts":js["engine_counts"],
                   "paired_matches":js["paired_matches"]},
    }
    if a.official_catalog or a.wpt_manifest:
        manifest = a.wpt_manifest.resolve(strict=True) if a.wpt_manifest else generated_manifest(a.wpt_source, out)
        r = catalog(a.wpt_git, manifest)
        (out/"wpt-catalog.json").write_text(json.dumps(r,indent=2)+"\n")
        results["wpt_manifest"] = {"status":"inventory_only",
                                  "listed_variants":r["all_wpt"]["listed_variants_total"],
                                  "report":"wpt-catalog.json"}
    else:
        results["wpt_manifest"] = {"status":"not_run","reason":"Pass -Dwpt-catalog=true."}
    regression = False
    if a.baseline:
        baseline = a.baseline.resolve(strict=True)
        diff = out / "delta.json"
        diff.unlink(missing_ok=True)
        rc = execute([sys.executable, "-B", HERE/"upstream_delta.py", "--baseline", baseline,
                      "--current", out, "--output", diff], HERE, (0,1))
        regression = rc != 0
        results["delta"] = {"status":json.loads(diff.read_bytes())["status"],"report":diff.name}
        if regression and not missing:
            results["status"] = "regression_or_incomparable"
    summary.write_text(json.dumps(results,indent=2)+"\n")
    print(f"Coverage ledger (not full compliance): {summary.relative_to(HERE)}",flush=True)
    return 2 if missing else int(a.strict or regression)


if __name__ == "__main__":
    raise SystemExit(main())
