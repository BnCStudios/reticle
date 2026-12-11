#!/usr/bin/env python3
"""Compare real native frozen Tailwind diagnostics without counting a frame."""
import argparse
import hashlib
import json
from pathlib import Path
import re

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("candidate", type=Path)
p.add_argument("--before", type=Path, required=True)
p.add_argument("--require-header", action="store_true")
p.add_argument("--require-winning-trace", action="store_true")
a = p.parse_args()
before_bytes = a.before.read_bytes()
if a.before.name == "native.json" and a.before.parent.name == "wave296-tailwind-title":
    if hashlib.sha256(before_bytes).hexdigest() != "094c7313c40d5fea9240055a28da3f01351c30edbe8a25ecc28772c7e9940d26":
        raise SystemExit("The recorded v250 negative-baseline receipt changed")
before = json.loads(before_bytes)
after = json.loads(a.candidate.read_bytes())
for k in ("stack", "exit", "stdout_bytes", "requests", "native_descriptor", "live_style_winners",
          "live_inline", "native_badges", "child_inline_requests"):
    if k not in before or k not in after or before[k] != after[k]:
        raise SystemExit(f"Retained production scope differs: {k}")
    if k == "stdout_bytes" and after[k] != 0:
        raise SystemExit("Renderer published bytes on this diagnostic")
if (len(after["native_badges"]), len(after["child_inline_requests"])) != (6,18):
    raise SystemExit("Expected exactly six native badges and 18 retained child inline requests")
winner = re.search(r"Tailwind copy winning deferred style held: property=(\w+) kind=(\w+) error=(\w+) value=([^\n]*)", before["stderr"])
if a.require_winning_trace and (not winner or winner[1] != "color" or "color-mix" not in winner[4]):
    raise SystemExit("A previously hypothesized CSS color-mix winner was not independently observed")
headers = after.get("first_code_header")
if a.require_header and not headers:
    raise SystemExit(f"First original code header still held: {after.get('header_hold')}")
if headers:
    prior = re.search(r"Tailwind title-only native metric: source=(\d+) face=(\d+) glyphs=(\d+) advance=(\d+) strut=(\d+) pad_top=(\d+) pad_bottom=(\d+)px64", before["stderr"])
    if not prior:
        raise SystemExit("Original independent native title-only proof missing")
    label, face, glyphs, advance, strut, pt, pb = map(int, prior.groups())
    code = after["child_inline_requests"][2]
    if headers != [int(code[0]), label, face, glyphs, advance, strut + pt + pb, int(code[-1])]:
        raise SystemExit("Bound header no longer closes with actual independent title/inline evidence")
print(json.dumps({
    "scope": "bounded native computed RGBA / original first code header; not whole code body/page/paint",
    "before_header_hold": before.get("header_hold"),
    "before_rejected_winner": winner.groups() if winner else None,
    "after_header_hold": after.get("header_hold"),
    "after_native_header": headers, "section_inline_px64": after["live_inline"][-1],
    "same_badges": 6, "same_inline_requests": 18, "emitted_bytes": 0
}, indent=2))
