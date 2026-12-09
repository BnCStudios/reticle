#!/usr/bin/env python3
"""Move only byte-identical, previously reviewed WPT-vendored Test262 cases to the standalone pin."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

PIN = "169bb1606b2fa39589677883e833eb5ebf210cd9"
VENDOR_PIN = "b0f0d0972a66d8d35665c16edba725889faef15b"
WPT_PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CHROME_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
CHROME_VERSION = "158.0.8127.107"
BASE_SHA = "63a20fbe14585c7d827befdfa2fb98f66145a9640b7316fce9ced31e7d4beb4d"
FUNCTIONS = (
    "dfadfa57dc15e4d9ae53ea263d892e5430d82c813b478c0948f8098b1ce3ef4e",
    "eb4930399ecae9af50ccbf8b60a8f4cbe968c8857d55c2dc6c3dea496de4a016",
)
ROSTERS = {
    "assign262": ("bfb90d00433eee47fa995788e7e4f93480ccd5ae2b3df73357ac24aabb77aeaa", "2e90e069991490555d2fac179819d57ac0a7b0df8558bd2276a258c94ad29330"),
    "coalesce262": ("60e55b4e71f73bb7f01a836979538feb4b95c2f9bb07728c8546d5a209024a31", "054766f381777adf35fba38558a970c8738cbe2b9d27f677f961c71a5ecace56"),
    "exp-log262": ("962ed373002fdfb5dc74759079f1297f8f44aff8ab936ccad178dff12aeba976", "c1a10dd8ec1b1f6e316945d655361a152934c4c7faafe8a7633c3e047e41ee6c"),
    "loops262": ("28b35eba966ca1ad1b12164e1ec82f9bff8344970f335e720890616f92a3498d", "61691f3e20dd37fcf6395c88d46e31b60f3e5e531e7d4eaafbcbde51e3802272"),
    "math262": ("8fcd906377695372f424a509a1de672ec40b2739c325062ad0abf337a3f3768d", "88ca2b0ca020cecc9a211bac924de22f856e906c59c4ada63410e64007af01a1"),
    "strings262": ("8c3b891d6c042bfd69beac2b45796dce9c209cfc7a0a23487c6c75404db8391e", "72cd63f1829065bdc606dab503f2e417864fe676f70bccec44314fe482cc471e"),
    "switch262": ("0b72bc21bbfd72c54737a37c27800bf213ab73ac54e083fe3cfe976b8c2c6e26", "0cd876bc104171faba5e4e9460ee7304aa403c5950efb795d744758a14f174ab"),
}
PATH = re.compile(r"test/(?:[.A-Za-z0-9_-]+/)*[.A-Za-z0-9_-]+\.js\Z")
FRONT = re.compile(r"/\*---(.*?)---\*/", re.S)


def check(ok, label):
    if not ok:
        raise ValueError(label)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def locked_json(path, sha):
    data = path.read_bytes()
    check(digest(data) == sha, f"unreviewed roster/evidence: {path.name}")
    return json.loads(data)


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], timeout=30)


def blob_id(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode("ascii") + b"\0" + data).hexdigest()


def native_expectation(reviewed, old, src):
    front = FRONT.findall(src)
    check(len(front) == 1, "invalid original frontmatter")
    front = front[0]
    flags = re.findall(r"(?m)^flags:\s*\[([^\]]*)\]", front)
    check(len(flags) <= 1 and (not flags or flags[0].strip() == "generated")
          and not re.search(r"(?m)^\s*includes\s*:", front), "unreviewed harness dependency or mode")
    check(not re.search(r"""["']use strict["']""", src), "unsafe directive instrumentation")
    # Default Test262 scripts require both sloppy and strict variants.
    check(not re.search(r"(?m)^\s*(?:features|flags):\s*$", front), "unexpected multiline feature/flag grammar")
    n = reviewed["assertions"]
    phase = reviewed.get("phase") or ("parse" if reviewed.get("parse_negative") else None)
    ty = reviewed.get("chromium_error") or ("SyntaxError" if phase == "parse" else None)
    if phase:
        ref = re.search(r"(?m)^negative:\s*\n\s+phase: (parse|runtime)\s*\n\s+type: (SyntaxError|ReferenceError)\s*$", front)
        check(bool(ref) and ref.groups() == (phase, ty) and n == 0, "prior negative differs from exact metadata")
    else:
        check(not re.search(r"(?m)^negative:", front) and n > 0, "prior positive differs from exact metadata")
    check(old["status"] == "pass" and old["zig"]["assertions"] == old["chromium"]["assertions"] == n
          and old["chromium"]["error"] == ty and not old["zig"]["assertion_failed"], "missing prior paired evidence")
    native_ty = reviewed.get("zig_error") or ({"SyntaxError": "InvalidSyntax", "ReferenceError": "MissingBinding"}.get(ty))
    if phase:
        check(old["zig"]["phase"] == phase and old["zig"]["error_name"] == native_ty, "prior native phase or exact error differs")
        # Distinguish the exact reviewed lexical-redeclaration early error
        # from any other parser failure. ECMAScript SwitchStatement early errors:
        # https://tc39.es/ecma262/#sec-switch-statement-static-semantics-early-errors
        if native_ty == "DuplicateBinding":
            check(ty == "SyntaxError" and phase == "parse" and
                  "/switch/syntax/redeclaration/" in reviewed["upstream_path"], "unapproved duplicate-binding classification")
    else:
        check(old["zig"]["error_name"] is None, "prior native positive has error")
    return ([phase, ty] if phase else {"assertions": n}), {"phase": phase, "error_name": native_ty, "assertions": n, "assertion_failed": False}


def build_enrollment(a, reserved, start_marker):
    candidates, omitted = [], []
    seen = set()
    for roster, (manifest_sha, report_sha) in ROSTERS.items():
        directory = a.rosters / roster
        manifest = locked_json(directory / "manifest.json", manifest_sha)
        old = locked_json(directory / "report.json", report_sha)
        check(manifest["wpt_revision"] == WPT_PIN and manifest["test262_revision"] == old["test262_revision"] == VENDOR_PIN
              and old["chromium_sha256"] == CHROME_SHA and old["passed"] == old["total"] == len(manifest["cases"]), "wrong prior roster")
        prior = {r["case"]:r for r in old["cases"]}
        check(len(prior) == len(manifest["cases"]), "ambiguous prior roster")
        for row in manifest["cases"]:
            path, source_file = row["upstream_path"], row["file"]
            check(bool(PATH.fullmatch(path)) and "/../" not in path and not path.endswith("_FIXTURE.js"), "bad upstream path")
            check(re.fullmatch(r"[.A-Za-z0-9_-]+\.js", source_file) is not None, "bad local fixture name")
            raw = (directory / source_file).read_bytes()
            check(len(raw) <= 8192 and digest(raw) == row["sha256"], "reviewed bytes changed")
            check(raw == (a.vendored / path).read_bytes(), "wrong vendored path or bytes")
            src = raw.decode("utf-8")
            check(start_marker not in src, "diagnostic marker conflicts with fixture")
            expect, native_expect = native_expectation(row, prior[path], src)
            entry = dict(path=path, roster=roster, blob=blob_id(raw), sha256=digest(raw))
            output = git(a.repo, "ls-tree", PIN, "--", path).decode()
            if not output:
                omitted.append(dict(**entry, cause="standalone_path_missing"))
                continue
            match = re.fullmatch(r"100644 blob ([0-9a-f]{40})\t([^\n]+)\n", output)
            check(bool(match) and match[2] == path, "ambiguous standalone Git path")
            if match[1] != entry["blob"] or git(a.repo, "cat-file", "blob", match[1]) != raw:
                omitted.append(dict(**entry, standalone_blob=match[1], cause="standalone_blob_mismatch"))
                continue
            if path in reserved or path in seen:
                omitted.append(dict(**entry, cause="already_counted" if path in reserved else "duplicate_input"))
                continue
            seen.add(path)
            for mode in ("non_strict", "strict"):
                candidates.append(dict(**entry, mode=mode, id=f"{path}#{mode}", expectation=expect, native_expectation=native_expect, source=src))
    return candidates, omitted


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ["repo", "vendored", "rosters", "standards", "baseline", "chromium", "harness", "output"]:
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    sys.path.insert(0, str(a.standards.resolve()))
    import test262_modes_v16 as modes
    from run_test262 import verify_harness
    from chromium_test262 import chromium_identity
    check(git(a.repo, "rev-parse", f"{PIN}^{{commit}}").decode().strip() == PIN, "standalone Git pin unavailable")
    base = locked_json(a.baseline, BASE_SHA)
    fn = locked_json(a.rosters / "functions262/manifest.json", FUNCTIONS[0])
    fn_evidence = locked_json(a.rosters / "functions262/report.json", FUNCTIONS[1])
    check(base["revision"] == fn["test262_revision"] == fn_evidence["test262_revision"] == PIN, "baseline pin changes")
    base_paths = {r["path"] for r in base["eligible_cases"] if r["chromium"] == r["zig"] == "match"}
    fn_paths = {r["upstream_path"] for r in fn["cases"]}
    check(len(base_paths) == base["paired_matches"] == 399 and len(fn_paths) == 34 and not base_paths & fn_paths and
          {r["case"] for r in fn_evidence["cases"] if r["status"] == "pass"} == fn_paths, "baseline enrollment changes")
    enrolled, omitted = build_enrollment(a, base_paths | fn_paths, modes.START)
    check((len(enrolled), len(omitted)) == (234, 4), "unexpected count before execution")
    chrome, version, chrome_sha = chromium_identity(a.chromium, CHROME_VERSION)
    check(chrome_sha == CHROME_SHA, "Chromium pin changed")
    binary = a.harness.resolve(strict=True)
    verify_harness(str(binary))
    mode_results = {}
    for start in range(0, len(enrolled), 50):
        group = enrolled[start:start+50]
        for row, observed in zip(group, modes.run_browser(chrome, group), strict=True):
            raw = modes.run_native(binary, row)
            cm = modes.status(observed, row["expectation"], False)
            zm = "match" if raw == row["native_expectation"] else "mismatch"
            # Parse-negative cannot be a caught or runtime-thrown SyntaxError.
            phase_expected = isinstance(row["expectation"], list) and row["expectation"][0] == "parse"
            if (phase_expected and observed["entered"]) or (not phase_expected and not observed["entered"]):
                cm = "wrong_entry_phase"
            stored = {k:v for k,v in row.items() if k != "source"}
            stored.update(chromium=cm, zig=zm, chromium_observed=observed, zig_observed=raw)
            mode_results.setdefault(row["path"], []).append(stored)
    files = [{
        "path": path, "modes": rows,
        "verified": len(rows) == 2 and all(r["chromium"] == "match" and r["zig"] == "match" for r in rows),
    } for path, rows in mode_results.items()]
    verified = sum(row["verified"] for row in files)
    result = {
        "schema": 1, "test262_revision": PIN, "wpt_revision": WPT_PIN, "vendored_revision": VENDOR_PIN,
        "native_sha256": digest(binary.read_bytes()), "chromium": {"version": version, "sha256": chrome_sha},
        "checked_sources": len(files) + len(omitted), "mode_pairs_attempted": len(enrolled),
        "mode_pair_dispositions": dict(Counter(r["zig"] + "/" + r["chromium"] for f in files for r in f["modes"])),
        "new_files_attempted": len(files), "new_verified": verified, "frozen_verified": 399, "functions_verified": 34,
        "total_verified_lower_bound": 433 + verified, "full_standalone_inventory": 53832,
        "verified_pct_of_full": round((433 + verified) * 100 / 53832, 6),
        "reviewed_inputs": ROSTERS, "skipped": omitted, "files": files,
    }
    a.output.write_text(json.dumps(result, indent=2) + "\n")
    print({k:v for k,v in result.items() if k in ("new_verified", "new_files_attempted", "total_verified_lower_bound", "mode_pair_dispositions")})
    return int(verified != len(files))


if __name__ == "__main__":
    raise SystemExit(main())
