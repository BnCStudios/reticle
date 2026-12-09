#!/usr/bin/env python3
import argparse
import json
from html.parser import HTMLParser
from pathlib import Path
import random
import statistics
import subprocess
import tempfile
from time import perf_counter_ns


class ChromiumTree(HTMLParser):
    """Project controlled, explicitly closed fixtures into the inspect format."""
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.nodes = []

    def append(self, kind, value):
        index = len(self.nodes)
        self.nodes.append({"kind": kind, "parent": self.stack[-1] if self.stack else None,
                           "value": value})
        return index

    def handle_starttag(self, tag, attrs):
        if attrs:
            raise ValueError("fixture attributes are outside this parity contract")
        self.stack.append(self.append("element", tag))

    def handle_endtag(self, tag):
        if not self.stack or self.nodes[self.stack[-1]]["value"] != tag:
            raise ValueError(f"unexpected closing tag: {tag}")
        self.stack.pop()

    def handle_data(self, data):
        if data.strip():
            self.append("text", data)


def chrome_nodes(stdout):
    parser = ChromiumTree()
    parser.feed(stdout)
    parser.close()
    if parser.stack or not parser.nodes:
        raise ValueError("Chromium output is empty or unbalanced")
    return parser.nodes


def zig_nodes(stdout):
    payload = json.loads(stdout)
    if payload.get("schema") != 1 or not isinstance(payload.get("nodes"), list):
        raise ValueError("unexpected Zig inspect schema")
    return [n for n in payload["nodes"] if n["kind"] != "text" or n["value"].strip()]


def run(argv):
    start = perf_counter_ns()
    result = subprocess.run(argv, capture_output=True, text=True, timeout=25)
    elapsed = (perf_counter_ns() - start) / 1e6
    if result.returncode:
        raise RuntimeError(f"{Path(argv[0]).name} exited {result.returncode}: {result.stderr[:1200]}")
    return result.stdout, elapsed


def measure(zig, chrome, fixture, repeats):
    expected = None
    durations = {"zig": [], "chromium": []}
    order = random.Random(37)
    for iteration in range(repeats + 1):
        with tempfile.TemporaryDirectory(prefix="zig-browser-parity-") as profile:
            commands = {
                "zig": ([zig, "inspect", str(fixture)], zig_nodes),
                "chromium": ([chrome, "--headless", "--no-first-run",
                              "--disable-background-networking", "--disable-component-update",
                              "--no-default-browser-check", "--disable-extensions",
                              f"--user-data-dir={profile}", "--dump-dom", fixture.as_uri()],
                             chrome_nodes),
            }
            engines = list(commands)
            order.shuffle(engines)
            nodes = {}
            for engine in engines:
                argv, convert = commands[engine]
                raw, elapsed = run(argv)
                nodes[engine] = convert(raw)
                if iteration:
                    durations[engine].append(elapsed)
            if nodes["zig"] != nodes["chromium"]:
                raise ValueError(f"{fixture.name}: DOM parity failed")
            if expected is not None and expected != nodes["zig"]:
                raise ValueError(f"{fixture.name}: non-deterministic projected DOM")
            expected = nodes["zig"]
    return {
        "fixture": fixture.name, "matched_nodes": len(expected), "launches_per_engine": repeats,
        "median_wall_ms": {k: round(statistics.median(v), 2) for k, v in durations.items()},
        "samples_wall_ms": {k: [round(x, 2) for x in v] for k, v in durations.items()},
    }


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Compare equivalent DOM projections on bundled offline fixtures.")
    ap.add_argument("--zig-browser", type=Path, required=True)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--chromium", type=Path)
    mode.add_argument("--expected-only", action="store_true",
                      help="compare to the explicitly written static fixtures, not Chromium")
    ap.add_argument("--repeats", type=int, default=7, choices=range(3, 31), metavar="3..30")
    args = ap.parse_args()
    zig = str(args.zig_browser.resolve(strict=True))
    fixtures = sorted(Path(__file__).resolve().with_name("fixtures").glob("*.html"))
    if not fixtures:
        raise SystemExit("bundled fixtures missing")
    if args.expected_only:
        checks = []
        for fixture in fixtures:
            expected = chrome_nodes(fixture.read_text(encoding="ascii"))
            args_for_case = [zig, "inspect", str(fixture)]
            one = zig_nodes(run(args_for_case)[0])
            two = zig_nodes(run(args_for_case)[0])
            if expected != one or one != two:
                raise SystemExit(f"{fixture.name}: static fixture match or repeatability failed")
            checks.append({"fixture": fixture.name, "matched_nodes": len(one)})
        print(json.dumps({"scope": "explicit static fixtures only, not Chromium",
                          "repeatable": True, "results": checks}, indent=2))
        raise SystemExit(0)
    chrome = str(args.chromium.resolve(strict=True))
    version, _ = run([chrome, "--version"])
    print(json.dumps({"scope": "wall time of fresh process including startup; offline static DOM projection only",
                      "chromium_version": version.strip(), "results": [
                          measure(zig, chrome, fixture, args.repeats) for fixture in fixtures
                      ]}, indent=2))
