"""Authored paired checks for CDO/CDC, var error recovery, and token boundaries."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path

from css_variable_comparison_v14 import chromium_identity, control

CHECKS = {
    "legacy_wrappers_do_not_hide_rules": ("<!-- p {color:green} -->", "green"),
    "cdo_in_condition_is_not_priority": ("p{color:red}@supports (color:var(--x) <!--){p{color:green}}", "green"),
    "cdc_in_condition_remains_a_token": ("p{color:red}@supports (--x: --> var(--y)){p{color:green}}", "green"),
    "delimiter_sequence_is_not_cdo": ("p{color:green}@supports (color:var(--x) < ! --){p{color:red}}", "green"),
    "cdo_in_an_unused_fallback_is_valid": ("p{color:red;--x:green;color:var(--x, <!--)}", "green"),
    "used_cdo_fallback_is_not_a_color": ("body{color:green} p{color:red;color:var(--x, <!--)}", "green"),
    "invalid_var_cannot_erase_earlier_declaration": ("p{--a:green;--a:var(--b,!);color:var(--a);color:var(--b,;)}", "green"),
    "duplicate_priority_cannot_replace_winner": ("p{--a:green;--b:red;--a:var(--b)!important!important;color:var(--a);color:var(--b)!important!important}", "green"),
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("chromium", "zig", "svg-rasterizer", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    chrome, version, digest = chromium_identity(args.chromium, "158.0.8127.107")
    zig = args.zig.resolve(strict=True)
    raster = args.svg_rasterizer.resolve(strict=True)

    def run(pair):
        css, expected = pair
        return control(chrome, zig, raster, css, expected)

    with ThreadPoolExecutor(max_workers=4) as pool:
        rows = dict(zip(CHECKS, pool.map(run, CHECKS.values()), strict=True))
    results = {name:(row["chromium_css_color"] == row["expected_css_color"] and row["zig"]["status"] == "pass")
               for name, row in rows.items()}
    args.output.write_text(json.dumps({"scope":"Authored token-syntax and color recovery controls, separate from WPT.",
                                     "chromium":{"version":version,"sha256":digest},
                                     "native_sha256":sha256(zig.read_bytes()).hexdigest(),
                                     "total":len(rows), "passed":sum(results.values()), "results":rows},
                                    indent=2)+"\n")
    print(results)
    return int(not all(results.values()))

if __name__ == "__main__":
    raise SystemExit(main())
