#!/usr/bin/env python3
"""Run every stock absolute-length-units-001 assertion against genuine Zig used geometry."""
import argparse
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import re
import subprocess

ROOT = next(p for p in Path(__file__).resolve().parents if (p / "zig-browser-compliance-v5").is_dir())
S = ROOT / "zig-browser-compliance-v5/standards"
spec = importlib.util.spec_from_file_location("strict_cssom", S / "goal-css47/cssom-exact.py")
h = importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)
PATH = "css/css-values/absolute-length-units-001.html"
ID = "/" + PATH
PIN = "22b4390bde89d62402ea51c089928e8dfdb34e39"
HELPERS = ["/resources/testharness.js", "/resources/testharnessreport.js"]
CHROME = next((ROOT / "chromium-reference-local/browsers").rglob("chrome-headless-shell-linux64/chrome-headless-shell"))
call_program = re.compile(rb'''
  var\ test_items\ =\ (\[(?:"[a-z0-9]+"(?:,\ )?)+\])\s+
  for\ \(var\ i\ =\ 0;\ i\ <\ test_items\.length;\ i\+\+\)\ \{\s*
  test\(function\(\)\{\s*
  var\ elem\ =\ document\.getElementById\(test_items\[i\]\);\s*
  assert_equals\(getComputedStyle\(elem\)\.width,\ getComputedStyle\(elem\)\.height,\ elem\.id\);\s*
  \},\ test_items\[i\]\)\s*\}
''', re.X)
style_grammar = re.compile(rb'\s*#([a-z0-9]+)\s*\{\s*width:\s*[0-9.]+[a-z]+;\s*height:\s*[0-9.]+[a-z]+;\s*\}', re.I)

def native_obs(exe, raw, wanted):
    p = subprocess.run([str(exe)], input=raw, capture_output=True, timeout=20)
    if p.returncode == 1 and not p.stdout:
        return {"status": "unsupported", "reason": p.stderr.decode(errors="replace").strip()}
    if p.returncode:
        return {"status": "runner_error", "reason": p.returncode}
    got = json.loads(p.stdout)
    assert got["document_sha256"] == sha256(raw).hexdigest()
    observations = {}
    for row in got["geometry"]:
        offset = row["source_name_offset"]
        assert isinstance(offset, int) and 0 < offset < len(raw) and raw[offset-1] == ord("<")
        m = re.match(rb'div id="([a-z0-9]+)">', raw[offset:])
        assert m is not None and row["fraction"] is None
        k = m[1].decode()
        assert k not in observations
        rect = row["rect"]
        observations[k] = {"width_px": rect["width"], "height_px": rect["height"]}
    full = list(observations) == wanted and len(observations) == len(wanted)
    success = full and all(v["width_px"] == v["height_px"] for v in observations.values())
    return {"status": "pass" if success else "mismatch", "complete": full, "observations": observations}

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for n in ("candidate", "baseline", "output"): ap.add_argument("--" + n, type=Path, required=True)
    a = ap.parse_args()
    base, candidate = [x.resolve(strict=True) for x in (a.baseline, a.candidate)]
    blobs = h.git_blobs(h.TREE)
    assert blobs[PATH] == ("100644", PIN)
    raw = h.verified_bytes(h.SOURCE / PATH, blobs[PATH])
    scripts = re.findall(rb"<script([^>]*)>(.*?)</script>", raw, re.S)
    assert len(scripts) == 3
    assert [x[0] for x in scripts[:2]] == [b' src="' + x.encode() + b'"' for x in HELPERS] and all(not x[1] for x in scripts[:2])
    assert not scripts[2][0]
    m = call_program.fullmatch(scripts[2][1].strip())
    assert m is not None, "upstream assertion grammar drifted"
    names = json.loads(m[1])
    style = re.findall(rb"<style>(.*?)</style>", raw, re.S)
    assert len(style) == 1
    tail = style[0]
    style_names = []
    while tail.strip():
        hit = style_grammar.match(tail)
        assert hit is not None
        style_names.append(hit[1].decode())
        tail = tail[hit.end():]
    assert style_names == names == [x.decode() for x in re.findall(rb'<div id="([a-z0-9]+)"> </div>', raw)]
    assert len(names) == len(set(names)) == 7
    assert sha256(CHROME.read_bytes()).hexdigest() == h.CHROME
    row = {"id": ID, "path": PATH, "blob": PIN, "sha256": sha256(raw).hexdigest(),
           "calls": [{"id": x} for x in names], "helpers": HELPERS}
    h.expected_name = lambda c: c["id"]
    chromium = h.chromium_run(CHROME, [row], [])[ID]
    old, new = (native_obs(exe, raw, names) for exe in (base, candidate))
    result = {"revision": h.REVISION, "population": 40514, "url": ID, "original_git_blob": PIN,
              "original_sha256": row["sha256"], "chromium_sha256": h.CHROME,
              "candidate_sha256": sha256(candidate.read_bytes()).hexdigest(),
              "baseline_sha256": sha256(base.read_bytes()).hexdigest(),
              "chromium": chromium, "old_native": old, "new_native": new,
              "verified_ids": [ID] if chromium["status"] == "match" and new["status"] == "pass" else []}
    a.output.write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result), flush=True)
    return 0 if result["verified_ids"] else 1

if __name__ == "__main__":
    raise SystemExit(main())
