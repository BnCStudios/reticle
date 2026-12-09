"""Pinned exact Test262 Number decimal census and deterministic binary64 differential."""
import hashlib
import json
import math
import os
from pathlib import Path
import random
import re
import struct
import subprocess
import sys
from collections import Counter

HERE = Path(__file__).resolve().parent
ROOT = next(p for p in HERE.parents if (p/"wide-test262-source").is_dir())
STAGE = ROOT/"wide-conformance-v45/number-stage"
BASELINE = STAGE/"baseline-native"
CANDIDATE = ROOT/"wide-conformance-v45/final-engine/bin/zig-test262-subset"
sys.path.insert(0, str(ROOT / "zig-browser-compliance-v5/standards"))
from chromium_test262 import chromium_identity, reference_tests

PIN = "169bb1606b2fa39589677883e833eb5ebf210cd9"
REPO = ["git", "-C", str(ROOT / "wide-test262-source")]
METHODS = ["toFixed", "toExponential", "toPrecision"]
CHROME = next((ROOT / "chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
BIN, VERSION, CHROME_SHA = chromium_identity(CHROME, "158.0.8127.107")

def git(*args):
    return subprocess.check_output(REPO + list(args), env={**os.environ, "GIT_NO_LAZY_FETCH": "1"}, timeout=5)

def native(lane, source):
    cp = subprocess.run([str(BASELINE if lane=="baseline" else CANDIDATE), "--phase-json"], input=source.encode(), capture_output=True, check=True, timeout=4)
    assert not cp.stderr, cp.stderr
    return json.loads(cp.stdout)

def matches(ref, outcome):
    return not (ref["error"] or outcome["error_name"] or outcome["assertion_failed"]) and ref["assertions"] == outcome["assertions"] > 0

def digest(x):
    return hashlib.sha256(x).hexdigest()

runs, excluded, references = [], [], []
paths = git("ls-tree", "-r", "--name-only", PIN, *["test/built-ins/Number/prototype/"+m for m in METHODS]).decode().splitlines()
for path in paths:
    raw = git("show", PIN+":"+path)
    source = raw.decode()
    front, body = source.split("---*/", 1)
    reason = None
    if re.search(r"(?m)^\s*(includes|negative|flags|features):", front):
        reason = "external-harness-or-unadmitted-metadata"
    elif "assert.throws" in body:
        reason = "needs-assert-throws-function-identity-lane"
    else:
        assert not re.search(r"\b(?:Function|eval|document|import|fetch|window|globalThis)\b", re.sub(r"//.*", "", body)), path
    if reason:
        excluded.append(dict(path=path, reason=reason, bytes_sha256=digest(raw)))
        continue
    for mode in ("sloppy", "strict"):
        executable = ('"use strict";\n' if mode == "strict" else "") + source
        key = path + "::" + mode
        runs.append(dict(id=key, path=path, mode=mode, bytes_sha256=digest(raw)))
        references.append(dict(id=key, source=executable))

refs = reference_tests(BIN, references)
for row, ref, src in zip(runs, refs, references, strict=True):
    row["chromium"] = ref
    for lane in ("baseline", "candidate"):
        out = native(lane, src["source"])
        row[lane] = out
        row[lane + "_match"] = matches(ref, out)
gain = sum(r["candidate_match"] and not r["baseline_match"] for r in runs)

# Numeric cases are chosen independently of engine behavior from frozen random
# bit patterns + exact boundary constants. Ask Chromium for each runtime value.
rng = random.Random(0xB01DFACE)
nums = [0., -0., 1.25, 2.55, 0.005, -0.005, 0.0000010000000001, 0.000000999999999, 1e21,
        1e20, 9.99, 999.9, 1.7976931348623157e308, 5e-324, 2.225073858507201e-308,
        2.2250738585072014e-308, 2.225073858507202e-308, 1000000000000000128.0]
while len(nums) < 160:
    n = struct.unpack("<d", rng.getrandbits(64).to_bytes(8, "little"))[0]
    if math.isfinite(n):
        nums.append(n)
probes = []
for idx, num in enumerate(nums):
    for method in METHODS:
        arg = str(rng.choice([0, 1, 2, 6, 10, 16, 17, 20, 42, 99, 100]))
        if method == "toPrecision" and arg == "0":
            arg = "1"
        if method == "toExponential" and idx % 4 == 0:
            arg = ""
        probes.append(dict(id=f"{method}.{idx}", target=True, source=f"({num!r}).{method}({arg})"))
authored = [
    ("boxed-receiver-and-coerced-argument", "assert(new Number(4.25).toFixed(new String('1'))==='4.3');"),
    ("exact-receiver-brand-and-bigint", "let a=false;let b=false;try{Number.prototype.toFixed.call('3',1);}catch(e){a=e.name==='TypeError';}try{(3).toPrecision(2n);}catch(e){b=e.name==='TypeError';}assert(a&&b);"),
    ("bad-range-order-and-nonfinite", "let a=false;let b=false;try{NaN.toFixed(-1);}catch(e){a=e.name==='RangeError';}try{(2).toPrecision(0);}catch(e){b=e.name==='RangeError';}assert(a&&b&&NaN.toPrecision(0)==='NaN'&&Infinity.toExponential(101)==='Infinity');"),
    ("direct-intrinsic-own-metadata", "assert(Number.prototype.toPrecision(2)==='0.0'&&Number.prototype.toFixed.length===1&&Number.prototype.toExponential.name==='toExponential');"),
]
generated = []
for src, row in zip(probes, reference_tests(BIN, probes), strict=True):
    assert row["error"] is None and row["value"]["kind"] == "string", row
    script = "assert.sameValue(" + src["source"] + "," + json.dumps(row["value"]["value"]) + ");"
    out = native("candidate", script)
    generated.append(dict(id=src["id"], expression=src["source"], chromium=row["value"]["value"], native=out,
                          match=matches(dict(row, assertions=1), out)))
auth_refs = reference_tests(BIN, [dict(id=id, source=s) for id,s in authored])
auth_rows = [dict(id=id, exact_source=s, chromium=ref, native=(out:=native("candidate", s)), match=matches(ref,out)) for (id,s),ref in zip(authored,auth_refs,strict=True)]
report = dict(test262_revision=PIN, tracked_files=len(paths), eligible_files=len(runs)//2, excluded=excluded,
              chromium_version=VERSION, chromium_sha256=CHROME_SHA,
              baseline_sha256=digest(BASELINE.read_bytes()), candidate_sha256=digest(CANDIDATE.read_bytes()),
              new_exact_modes=gain, matched_modes=sum(r["candidate_match"] for r in runs),
              unsupported_or_mismatch_modes=sum(not r["candidate_match"] for r in runs), exact=runs, generated=generated, authored=auth_rows)
(HERE / "number-decimal-final.json").write_text(json.dumps(report, indent=2)+"\n")
print(f"{len(paths)} tracked, {len(runs)//2} eligible; {gain} new exact modes, {sum(r['candidate_match'] for r in runs)}/{len(runs)} candidate, randomized {sum(r['match'] for r in generated)}/{len(generated)}, authored {sum(r['match'] for r in auth_rows)}/{len(auth_rows)}")
for r in (r for r in runs if not r["candidate_match"]):
    print(r["id"], r["candidate"], r["chromium"])
for r in (r for r in generated+auth_rows if not r["match"]):
    print(r)
assert all(r["match"] for r in generated+auth_rows)
