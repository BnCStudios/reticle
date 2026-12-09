"""Replay whole primitive BigInt files from the exact pin in required modes."""
import argparse
from collections import Counter, defaultdict
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
spec = importlib.util.spec_from_file_location("closed", ROOT / "goal-v41/test262-closed.py")
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)
c.PURE_CALLS = c.PURE_CALLS | {"BigInt"}
c.MEMBERS["BigInt"] = {"asIntN", "asUintN"}
c.STRING_METHODS |= {"valueOf"}

def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("repo", "harness", "chromium", "output"):
        p.add_argument("--"+key, type=Path, required=True)
    a = p.parse_args()
    exe, version, chrome_sha = c.chromium_identity(a.chromium, c.CHROMIUM_VERSION)
    if chrome_sha != c.CHROMIUM_SHA:
        raise ValueError("Chromium pin mismatch")
    harness = a.harness.resolve(strict=True)
    c.verify_harness(str(harness))
    paths = c.inventory(a.repo)
    standalone = sum(not path.endswith("_FIXTURE.js") for path, _ in paths)
    if standalone != 53832:
        raise ValueError("Unexpected Test262 inventory")
    scopes = ("test/built-ins/BigInt/", "test/language/literals/bigint/", "test/language/expressions/",
              "test/language/types/bigint/", "test/staging/sm/BigInt/")
    fixtures, details, refused = [], {}, Counter()
    for path, blob, raw in c.all_blobs(a.repo, [(p,b) for p,b in paths if p.startswith(scopes)
                                                           and not p.endswith("_FIXTURE.js")]):
        if b"BigInt" not in raw and b"bigint" not in raw.lower():
            continue
        try:
            src, expectation, modes, tags = c.classify(raw, True)
        except c.Refusal as e:
            refused[str(e)] += 1
            continue
        has_api = any(t[1] == "BigInt" for t in c.Closed(src).ts)
        if not (has_api or "bigint-primitive" in tags or "/bigint/" in path.lower()):
            continue
        details[path] = dict(blob=blob, sha256=hashlib.sha256(raw).hexdigest(), modes=modes)
        fixtures.extend(dict(id=f"{path}#{m}",path=path,mode=m,source=src,expectation=expectation) for m in modes)
    rows = []
    for i in range(0, len(fixtures), 80):
        batch = fixtures[i:i+80]
        for item, ref in zip(batch, c.run_browser(exe,batch), strict=True):
            try:
                native = c.run_native(harness,item)
            except (ValueError, RuntimeError, OSError, subprocess.SubprocessError):
                native = None
            exp = item["expectation"]
            rows.append(dict(path=item["path"],mode=item["mode"],expectation=exp,
                             zig=c.status(native,exp,True) if native else "runner_error",
                             chromium=c.status(ref,exp,False),zig_observed=native,chromium_observed=ref))
    grouped=defaultdict(list)
    for row in rows:
        grouped[row["path"]].append(row)
    ids=sorted(path for path, group in grouped.items()
        if sorted(r["mode"] for r in group)==sorted(details[path]["modes"])
        and all(r["zig"]==r["chromium"]=="match" for r in group))
    report=dict(pin=c.PIN,standalone=standalone,browser=dict(version=version,sha256=chrome_sha),
                native_sha256=hashlib.sha256(harness.read_bytes()).hexdigest(),admitted_details=details,
                refused=refused,admitted_files=len(details),attempted_modes=len(rows),results=rows,
                verified_ids=ids,verified_all_required_modes=len(ids))
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print(f"{len(ids)}/{len(details)} BigInt focus, {len(rows)} modes", flush=True)

if __name__=="__main__":
    main()
