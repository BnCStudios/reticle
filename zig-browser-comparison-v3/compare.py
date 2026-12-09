#!/usr/bin/env python3
"""Independent semantic comparison of a deliberately narrow projection."""
import argparse
import hashlib
import html
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import urllib.parse

CASES = Path(__file__).with_name("cases.json")
CHROMIUM_JS = """<pre id="local-projection-observation"></pre><script>
const rows = Array.from(document.querySelectorAll('button'))
  .filter(b => !b.closest('[hidden]'))
  .map(b => [b.textContent.replace(/[\\t\\n\\f\\r ]+/g, ' ').trim(),
            !b.matches(':disabled')]);
document.getElementById('local-projection-observation').textContent =
  JSON.stringify(rows);
</script>"""
OBSERVATION = re.compile(
    r'<pre id="local-projection-observation">(.*?)</pre>', re.DOTALL
)
CHROMIUM_NAMES = ("chromium", "chromium-browser", "google-chrome", "chrome")
MAX_OUTPUT = 1_048_576


def execute(cmd, *, timeout, payload=None):
    result = subprocess.run(cmd, input=payload, stdin=None if payload is not None else subprocess.DEVNULL,
                            capture_output=True, check=False, timeout=timeout)
    if result.returncode != 0:
        raise ValueError(f"driver exited {result.returncode}")
    if not result.stdout or len(result.stdout) > MAX_OUTPUT:
        raise ValueError("missing or excessive stdout")
    return result.stdout.decode("utf-8", errors="strict")


def zig_rows(binary, source, timeout):
    parsed = json.loads(execute([binary, "snapshot"], payload=source.encode(), timeout=timeout))
    if not isinstance(parsed, dict) or parsed.get("schema") != 1 or parsed.get("generation") != 1:
        raise ValueError("snapshot schema or fresh-generation mismatch")
    if not isinstance(parsed.get("nodes"), list):
        raise ValueError("invalid snapshot nodes")
    rows = []
    for node in parsed["nodes"]:
        if node["kind"] == "button":
            label, disabled, action = node["text"], node["disabled"], node["action"]
            if not isinstance(label, str) or type(disabled) is not bool:
                raise ValueError("invalid button fields")
            if not disabled and (type(action) is not int or action <= 0):
                raise ValueError("enabled Zig action has no positive ID")
            rows.append([label, not disabled])
    return rows


def chromium_rows(binary, source, timeout):
    document = '<!doctype html><meta charset="utf-8">' + source + CHROMIUM_JS
    target = "data:text/html;charset=utf-8," + urllib.parse.quote(document, safe="")
    with tempfile.TemporaryDirectory(prefix="local-projection-chromium-") as profile:
        output = execute([
            binary, "--headless", "--disable-gpu", "--no-first-run",
            "--no-default-browser-check", "--disable-background-networking",
            f"--user-data-dir={profile}", "--dump-dom", target,
        ], timeout=timeout)
    matches = OBSERVATION.findall(output)
    if len(matches) != 1:
        raise ValueError("driver did not return one DOM observation")
    parsed = json.loads(html.unescape(matches[0]))
    if not isinstance(parsed, list) or any(
        not isinstance(row, list) or len(row) != 2
        or not isinstance(row[0], str) or type(row[1]) is not bool
        for row in parsed
    ):
        raise ValueError("invalid observation schema")
    return parsed


def observe(driver, binary, source, expected, timeout):
    if binary is None:
        return {"status": "unavailable", "reason": "no executable found"}
    try:
        rows = driver(binary, source, timeout)
    except subprocess.TimeoutExpired:
        return {"status": "error", "reason": "driver timeout"}
    except (OSError, ValueError, TypeError, KeyError) as exc:
        reason = str(exc)
        if isinstance(exc, OSError):
            reason = f"driver launch failed ({exc.__class__.__name__})"
        return {"status": "error", "reason": reason}
    return {"status": "pass" if rows == expected else "mismatch", "observed": rows}


def find_chromium(explicit):
    if explicit:
        return explicit
    return next((candidate for name in CHROMIUM_NAMES if (candidate := shutil.which(name))), None)


def collect(cases, zig, chromium, timeout):
    report = {
        "schema": 1,
        "workload": "ordered HTML button text and enabled state (ignoring HTML-hidden subtrees)",
        "boundary": "fresh child process per case; fresh Chromium profile per case",
        "warm": "not measured; equivalent persistent adapters do not exist",
        "performance": "not measured; adapter setup and output differ",
        "ratio": None,
        "cases": [],
    }
    for case in cases:
        source, expected = case["html"], case["expected"]
        observations = {
            "zig": observe(zig_rows, zig, source, expected, timeout),
            "chromium": observe(chromium_rows, chromium, source, expected, timeout),
        }
        report["cases"].append({
            "id": case["id"], "fixture_sha256": hashlib.sha256(source.encode()).hexdigest(),
            "expected": expected, **observations,
        })
    pair_passes = sum(all(row[engine]["status"] == "pass" for engine in ("zig", "chromium"))
                      for row in report["cases"])
    report["paired_correct"] = pair_passes
    report["paired_complete"] = bool(cases) and pair_passes == len(cases)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", required=True, help="Path to the zig-live-form executable")
    parser.add_argument("--chromium", help="Path to Chromium (autodiscovered if omitted)")
    parser.add_argument("--timeout", type=int, default=10, help="Seconds per engine/case (1–60)")
    args = parser.parse_args()
    if not 1 <= args.timeout <= 60:
        parser.error("--timeout must be between 1 and 60")
    cases = json.loads(CASES.read_text())
    report = collect(cases, args.zig, find_chromium(args.chromium), args.timeout)
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0 if report["paired_complete"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
