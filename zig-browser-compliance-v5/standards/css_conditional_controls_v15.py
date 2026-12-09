"""Authored controls for conditional declaration syntax and computed wide keywords."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path

from css_variable_comparison_v14 import chromium_identity, control

CHECKS = {
    "mixed_deferred_tokens": ("color: 3px calc(var(--tone) + 1px)", True),
    "adjacent_references": ("background-color:var(--tone)var(--shade)", True),
    "empty_custom_value": ("--token:", True),
    "nested_block_fallback": ("color:var(--tone, [red; blue])", True),
    "quoted_function_spelling": ("color:'var(--tone)'", False),
    "not_a_custom_identifier": ("color:var(tone)", False),
    "unknown_property": ("unknown-demo-property:var(--tone)", False),
    "two_priorities": ("--tone:var(--a) !important !important", False),
    "invalid_fallback_semicolon": ("color:var(--tone, ;)", False),
    "nested_curly_blocks": ("--token:{[var(--tone)]}", True),
}
# A malformed outer rule is dropped, not a valid negated declaration.
MALFORMED_RULES = {
    "bad_url_token": "p{color:red} @supports not (color:url(var(--tone))) {p{color:green}}",
    "unmatched_square_bracket": "p{color:red} @supports not (color:var(--tone,[)) {p{color:green}}",
}
COMPUTED = {
    "fallback_inherit": "body{--ink:green}p{--ink:var(--absent,inherit);color:var(--ink,red)}",
    "fallback_unset": "body{--ink:green}p{--ink:var(--absent,unset);color:var(--ink,red)}",
    "fallback_initial": "body{--ink:red}p{--ink:var(--absent,initial);color:var(--ink,green)}",
    "inherit_missing_parent": "p{--ink:var(--absent,inherit);color:var(--ink,green)}",
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("chromium", "zig", "svg-rasterizer", "output"):
        parser.add_argument("--"+name, type=Path, required=True)
    a = parser.parse_args()
    chrome, version, digest = chromium_identity(a.chromium, "158.0.8127.107")
    inputs = {name: f"p{{color:red}} @supports {'not ' if not yes else ''}({decl}) {{p{{color:green}}}}"
              for name, (decl, yes) in CHECKS.items()}
    inputs.update(COMPUTED)
    inputs.update(MALFORMED_RULES)
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = dict(zip(inputs, pool.map(lambda key: control(chrome, a.zig.resolve(), a.svg_rasterizer.resolve(), inputs[key],
                                                               "red" if key in MALFORMED_RULES else "green"), inputs), strict=True))
    states = {key: (row["chromium_css_color"] == row["expected_css_color"] and row["zig"]["status"] == "pass")
              for key, row in results.items()}
    a.output.write_text(json.dumps({
        "scope": "Authored computed color controls, not WPT",
        "browser": {"version": version, "sha256": digest},
        "native_sha256": hashlib.sha256(a.zig.read_bytes()).hexdigest(),
        "passed": sum(states.values()),
        "total": len(states),
        "failed": [k for k, ok in states.items() if not ok],
        "results": results,
    }, indent=2)+"\n")
    print(states)
    return int(not all(states.values()))

if __name__ == "__main__":
    raise SystemExit(main())
