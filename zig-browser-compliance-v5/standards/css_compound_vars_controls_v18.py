"""Authored paired checks of compound var substitution, inheritance and token boundaries."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path

from css_variable_comparison_v14 import chromium_identity, control

CHECKS = {
    "functional_components": ("p{--first:0;--middle:128;--last:0;color:rgb(var(--first),var(--middle),var(--last))}", "green"),
    "adjacent_comma_tokens": ("p{--first:0,;--middle:128,;--last:0;color:rgb(var(--first)var(--middle)var(--last))}", "green"),
    "empty_fallback_contributes_no_token": ("p{color:red;color:var(--missing,) green}", "green"),
    "composed_custom_property_is_computed_before_inheritance": ("body{--base:128;--ink:rgb(0,var(--base),0)}p{--base:0;color:var(--ink)}", "green"),
    "literal_and_variable_identifiers_do_not_merge": ("body{color:green}p{--a:dark;color:var(--a)red}", "green"),
    "multiple_references_may_not_resurrect_prior_winner": ("body{color:green}p{--a:orange;--b:red;color:crimson;color:var(--a)var(--b)}", "green"),
    "missing_function_argument_declaration_falls_back_to_inherited": ("body{color:green}p{color:red;color:rgb(0,var(--missing),0)}", "green"),
    "quoted_var_spelling_is_not_a_reference": ("p{--a:'var(--absent)';--base:green;color:var(--base,var(--a))}", "green"),
    "compound_fallback_is_substituted": ("p{--component:128;color:var(--missing, rgb(0,var(--component),0))}", "green"),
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
    args.output.write_text(json.dumps({"scope":"Authored compound variable substitution controls, separate from WPT.",
                                     "chromium":{"version":version,"sha256":digest},
                                     "native_sha256":sha256(zig.read_bytes()).hexdigest(),
                                     "total":len(rows), "passed":sum(results.values()), "results":rows},
                                    indent=2)+"\n")
    print(results)
    return int(not all(results.values()))

if __name__ == "__main__":
    raise SystemExit(main())
