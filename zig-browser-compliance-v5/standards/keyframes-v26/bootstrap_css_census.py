"""Inventory the exact frozen Bootstrap Dashboard CSS without executing it.

This is a structural census, not a standards-conformance parser, matcher, or
renderer. It preserves byte offsets. Unknown at-rule bodies are counted but
not assigned a grammar; nested selectors/escaping are not normalized.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re

PINS = {
    "bootstrap.min.css": "9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d",
    "dashboard.css": "36c0b73e2cfabeaac6816001cdeb3f1b1c6af4351e3d5092b8d8240027a99b1d",
}
GROUPS = frozenset((b"media", b"supports", b"layer", b"container", b"scope", b"keyframes", b"-webkit-keyframes", b"starting-style"))
DECLARATION_AT_RULES = frozenset((b"font-face", b"page", b"counter-style", b"property"))
CLOSER = {40:41, 91:93, 123:125}
WS = b" \t\r\n\f"
COMMENT = re.compile(rb"/\*.*?\*/", re.S)


def delimiters(data: bytes, start: int, stop: int, wanted: bytes):
    """Yield top-level structural delimiters and validate nested pairs."""
    stack: list[int] = []
    quote = 0
    p = start
    while p < stop:
        c = data[p]
        if c == 92:  # escaped quote or structural byte; CSS hex digits are inert
            if p + 1 >= stop:
                raise ValueError(f"Dangling escape at byte {p}")
            p += 2
            continue
        if quote:
            if c == quote:
                quote = 0
            p += 1
            continue
        if c in (34, 39):
            quote = c
        elif c == 47 and p + 1 < stop and data[p + 1] == 42:
            end = data.find(b"*/", p + 2, stop)
            if end < 0:
                raise ValueError(f"Unterminated comment at byte {p}")
            p = end + 2
            continue
        elif not stack and c in wanted:
            yield p, c
        if c in CLOSER:
            stack.append(CLOSER[c])
        elif c in CLOSER.values():
            if not stack or c != stack.pop():
                raise ValueError(f"Unmatched closer at byte {p}")
        p += 1
    if stack or quote:
        raise ValueError(f"Unterminated block or quote (start {start}, end {stop})")


def split(data: bytes, start: int, end: int, separator: bytes):
    for p, _ in delimiters(data, start, end, separator):
        yield start, p
        start = p + 1
    if start < end:
        yield start, end


def untrivia(data: bytes, start: int, end: int) -> int:
    while start < end:
        if data[start] in WS:
            start += 1
        elif data.startswith(b"/*", start):
            close = data.find(b"*/", start + 2, end)
            if close < 0:
                raise ValueError(f"Unterminated comment at byte {start}")
            start = close + 2
        else:
            break
    return start


def label(value: bytes) -> str:
    return value.decode("utf-8", "strict")


def census(data: bytes, name: str) -> dict:
    totals: Counter = Counter()
    properties: Counter = Counter()
    custom_properties: Counter = Counter()
    at_rules: Counter = Counter()
    conditional_preludes: dict[str, Counter] = {}
    max_rules: dict = {}
    examples: list = []

    def declarations(start, stop):
        names = []
        for entry, end in split(data, start, stop, b";"):
            entry = untrivia(data, entry, end)
            if entry >= end:
                continue
            sep = next(delimiters(data, entry, end, b":"), None)
            if sep is None:
                totals["unclassified_declaration_segments"] += 1
                continue
            key = COMMENT.sub(b"", data[entry:sep[0]]).strip()
            if not key:
                totals["unclassified_declaration_segments"] += 1
                continue
            names.append(key)
            (custom_properties if key.startswith(b"--") else properties)[label(key if key.startswith(b"--") else key.lower())] += 1
        return names

    def sheet(start, end, parents=()):
        totals["maximum_group_depth"] = max(totals["maximum_group_depth"], len(parents))
        for p, stop, done, delim in rule_blocks(data, start, end):
            prelude = data[p:stop].strip()
            if prelude.startswith(b"@"):
                word = re.match(rb"@([A-Za-z-]+)", prelude)
                if not word:
                    raise ValueError(f"Unrecognized at-rule prelude at byte {p}")
                kind = word[1].lower()
                at_rules[label(kind)] += 1
                if delim == 59:
                    continue
                if kind in GROUPS:
                    conditional_preludes.setdefault(label(kind), Counter())[label(prelude[word.end():].strip())] += 1
                    sheet(stop + 1, done - 1, (*parents, kind))
                elif kind in DECLARATION_AT_RULES:
                    declarations(stop + 1, done - 1)
                else:
                    totals["uncataloged_at_rule_blocks"] += 1
                continue
            if delim != 123:
                raise ValueError(f"Blockless qualified rule at byte {p}")
            in_animation = any(k in (b"keyframes", b"-webkit-keyframes") for k in parents)
            totals["keyframe_rules" if in_animation else "qualified_rules"] += 1
            keys = declarations(stop + 1, done - 1)
            row = {
                "selector": label(prelude[:512]),
                "byte_offset": p,
                "byte_length": done - p,
                "declarations": len(keys),
                "custom_properties": sum(k.startswith(b"--") for k in keys),
                "non_custom_properties": sum(not k.startswith(b"--") for k in keys),
                "selectors": sum(1 for _ in split(data, p, stop, b",")),
                "parents": list(map(label, parents)),
            }
            if not in_animation:
                totals["unconditional_qualified_rules" if not parents else "grouped_qualified_rules"] += 1
                totals["selector_branches"] += row["selectors"]
                if len(examples) < 8:
                    examples.append(row)
                for field in ("declarations", "custom_properties", "non_custom_properties", "selectors", "byte_length"):
                    if field not in max_rules or row[field] > max_rules[field][field]:
                        max_rules[field] = row
                for number in (8, 16, 32, 64, 96, 116):
                    if len(keys) > number:
                        totals[f"rules_over_{number}_declarations"] += 1

    sheet(0, len(data))
    totals["distinct_properties"] = len(properties)
    totals["distinct_custom_property_names"] = len(custom_properties)
    totals["ordinary_property_declarations"] = sum(properties.values())
    totals["custom_property_definitions"] = sum(custom_properties.values())
    return {
        "name": name,
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "counts": dict(sorted(totals.items())),
        "at_rules": dict(sorted(at_rules.items())),
        "group_preludes": {k: dict(sorted(v.items())) for k, v in sorted(conditional_preludes.items())},
        "property_declarations": dict(properties.most_common()),
        "custom_property_definitions": dict(custom_properties.most_common()),
        "first_qualified_rules": examples,
        "largest_qualified_rules": max_rules,
    }


def rule_blocks(data, start, stop):
    """Yield each rule's prelude and body boundary using one lexical pass."""
    # A block opener/closer pair is tracked by the shared delimiter scanner.
    boundaries = delimiters(data, start, stop, b"{;")
    pending = iter(boundaries)
    while start < stop:
        p = untrivia(data, start, stop)
        if p == stop:
            return
        event = next(pending, None)
        if event is None:
            raise ValueError(f"Missing rule terminator at byte {p}")
        sep, delim = event
        if delim == 59:
            yield p, sep, sep + 1, delim
            start = sep + 1
            continue
        closing = matching_brace(data, sep, stop)
        yield p, sep, closing + 1, delim
        start = closing + 1


def matching_brace(data: bytes, start: int, stop: int) -> int:
    # Scan the inside as top-level, then terminate on the first unpaired }.
    event = next(delimiters(data, start + 1, stop, b"}"), None)
    if event is None:
        raise ValueError(f"Unterminated rule at byte {start}")
    return event[0]


def selftest():
    synthetic = (b'/* { ignore } */ @media (a:b) { '
                 b'a[data-x="}"], :is(b,c) { --x: {r:"; }"}; q: "}"; '
                 b'color: rgb(0,0,0); /* ; : */ } } @keyframes a { from { color: red } }')
    r = census(synthetic, "owned-control")
    assert r["counts"]["qualified_rules"] == 1 and r["counts"]["keyframe_rules"] == 1
    assert r["counts"]["selector_branches"] == 2 and r["first_qualified_rules"][0]["declarations"] == 3
    assert r["custom_property_definitions"] == {"--x": 1}
    assert r["property_declarations"] == {"color": 2, "q": 1}
    assert r["at_rules"] == {"keyframes": 1, "media": 1}
    assert census(b'a\\{b {color: red}', "escaped-control")["counts"]["qualified_rules"] == 1
    for invalid in (b"a{color:red", b'a{ color:"}', b"a{ /* hidden }"):
        try:
            census(invalid, "must-fail")
        except ValueError:
            pass
        else:
            raise AssertionError(f"Expected lexical error: {invalid!r}")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--folder", type=Path, required=True)
    cli.add_argument("--output", type=Path, required=True)
    args = cli.parse_args()
    selftest()
    rows = []
    for name, expected in PINS.items():
        data = (args.folder / name).read_bytes()
        if hashlib.sha256(data).hexdigest() != expected:
            raise ValueError(f"Unrecognized frozen bytes: {name}")
        rows.append(census(data, name))
    assert rows[0]["first_qualified_rules"][0]["custom_properties"] == 117
    assert rows[0]["at_rules"]["keyframes"] == 5
    assert sum(row["bytes"] for row in rows) == 232999
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps({
        "schema": 1,
        "scope": "Structural inventory of exact frozen response bytes. Counts all conditional branches, not matched rules or rendered CSS. No execution, substitutions or resource requests.",
        "total_bytes": sum(row["bytes"] for row in rows),
        "inputs": rows,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
