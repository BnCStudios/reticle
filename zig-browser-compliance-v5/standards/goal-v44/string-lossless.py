#!/usr/bin/env python3
"""Lossless UTF-16 and String builtins on an unchanged whole-file Test262 cohort."""
import argparse
from collections import Counter, defaultdict
import importlib.util
import json
from pathlib import Path
import re

STD = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("string_cohort", STD / "goal-v43/string-cohort.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
m.METHODS |= {"padStart", "padEnd", "isWellFormed", "toWellFormed"}
m.closed.MEMBERS["String"] = {"fromCharCode", "fromCodePoint"}
V43_SHA = "d263e2d41b10016536da3f4ee7286e625be544fd2bb042a0dbf998548eeff337"
FAMILIES = m.FAMILIES + ("test/language/expressions/addition/", "test/language/expressions/relational/")
STRING_INTEREST = re.compile(rb"\\u(?:[dD][89aAbBcCdDeEfF][a-fA-F0-9]{2}|\{[dD][89aAbBcCdDeEfF][a-fA-F0-9]{2}\})|\b(?:fromCharCode|fromCodePoint|padStart|padEnd|isWellFormed|toWellFormed)\b")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("repo", "v41", "v42", "v43", "chromium", "harness", "output"):
        parser.add_argument("--"+arg, type=Path, required=True)
    a = parser.parse_args()
    v41, v42, v43 = m.pinned(a.v41, m.BASE_SHA), m.pinned(a.v42, m.V42_SHA), m.pinned(a.v43, V43_SHA)
    prior = ({i for group in v41["segments"].values() for i in group} |
             {i for v in (v42,v43) for lane in v["lanes"] for i in lane["files"]})
    if len(prior) != v43["verified"] or v43["pin"] != m.PIN:
        raise ValueError("wrong v43 baseline union")
    binary = a.harness.resolve(strict=True)
    chrome, version, ch = m.chromium_identity(a.chromium, m.closed.CHROMIUM_VERSION)
    if ch != m.closed.CHROMIUM_SHA:
        raise ValueError("wrong Chromium pin")
    m.verify_harness(str(binary))
    setup = m.vendor_setup(a.repo)
    guards = m.controls(chrome, binary, setup)
    choices = [(p,b) for p,b in m.inventory(a.repo) if p not in prior and p.startswith(FAMILIES) and not p.endswith("_FIXTURE.js")]
    rows, attempted, refused = [], {}, Counter()
    for path, blob, raw in m.all_blobs(a.repo, choices):
        if raw is None:
            raise ValueError("missing Git blob")
        if not STRING_INTEREST.search(raw):
            continue
        try:
            src, expectation, modes, tags = m.classify(raw)
        except m.closed.Refusal as exc:
            refused[str(exc)] += 1
            continue
        attempted[path] = {"blob":blob, "sha256":m.digest(raw), "modes":modes, "tags":tags}
        rows.extend(dict(path=path,id=f"{path}#{mode}",mode=mode,source=src,expectation=expectation) for mode in modes)
    seen, results = defaultdict(list), []
    for start in range(0,len(rows),48):
        batch=rows[start:start+48]
        for row, ref in zip(batch,m.browser_batch(chrome,batch,setup),strict=True):
            raw = m.run_native(binary,row)
            z, c = m.status(raw,row["expectation"],True), m.status(ref,row["expectation"],False)
            should_enter = not isinstance(row["expectation"], list) or row["expectation"][0] != "parse"
            if should_enter != ref["entered"]:
                c = "entry_phase_mismatch"
            recorded = {k:v for k,v in row.items() if k != "source"}
            recorded.update(zig=z,chromium=c,zig_observed=raw,chromium_observed=ref)
            seen[row["path"]].append(recorded)
            results.append(recorded)
    good = sorted(p for p,r in seen.items() if sorted(x["mode"] for x in r) == sorted(attempted[p]["modes"]) and
                  all(x["zig"] == x["chromium"] == "match" for x in r))
    report = dict(scope="Pinned unmodified complete String fixtures; no TypeError guards rewritten or skipped",
                  pin=m.PIN, browser={"version":version,"sha256":ch}, native_sha256=m.digest(binary.read_bytes()),
                  standalone=53832, prior_count=len(prior), admitted_files=len(attempted), attempted_modes=len(results),
                  controls=guards, refused=dict(refused), verified_ids=good, verified_all_required_modes=len(good),
                  admitted_details=attempted, results=results)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print(f"{len(good)}/{len(attempted)} exact new files; {len(results)} modes")
if __name__ == "__main__":
    main()
