#!/usr/bin/env python3
"""Offline grammar projection, not an engine or full WPT conformance run."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

from playwright.sync_api import sync_playwright

WPT_PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
CSS_WIDE = {"inherit", "initial", "unset", "revert"}
SUPPLEMENTAL = [
    ("dark/**/light", True), ("--future", True), (r"d\61 rk", True),
    ("dark\u2003light", True), ("light only dark", False),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("wpt", "chromium", "zig"):
        parser.add_argument("--" + name, type=Path, required=True)
    args = parser.parse_args()
    rows, fixture_sha256 = [], {}
    for suffix, expected in (("valid", True), ("invalid", False)):
        file = f"css/css-color-adjust/parsing/color-scheme-{suffix}.html"
        fixture = (args.wpt / file).read_bytes()
        fixture_sha256[file] = hashlib.sha256(fixture).hexdigest()
        for value in re.findall(
            r'test_(?:in)?valid_value\("color-scheme", "([^"]+)"', fixture.decode()
        ):
            rows.append(dict(source=file, value=value, expected=expected))
    rows += [dict(source="supplemental", value=v, expected=e) for v, e in SUPPLEMENTAL]
    if len(rows) != 43:
        raise SystemExit("Unexpected pinned fixture case count")
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(
            executable_path=str(args.chromium.resolve()), chromium_sandbox=True,
            args=["--disable-background-networking"],
        )
        page = browser.new_page(offline=True, java_script_enabled=False)
        results = page.evaluate(
            "values => values.map(v => CSS.supports('color-scheme', v))",
            [row["value"] for row in rows],
        )
        browser_version = browser.version
        browser.close()

    assertions = ['const std = @import("std");', 'const p = @import("color");',
                  'test "standalone grammar projection" {']
    for row, result in zip(rows, results, strict=True):
        row["chromium_accepts"] = result
        if result != row["expected"]:
            raise SystemExit(f"Chromium disagrees with expectation: {row}")
        value = row["value"]
        literal = '"' + "".join(f"\\x{b:02x}" for b in value.encode()) + '"'
        if value in CSS_WIDE:
            row["zig_standalone"] = "delegated-to-cascade"
        elif "\\" in value:
            row["zig_standalone"] = "unsupported-escape"
            assertions.append(
                f"try std.testing.expectError(error.UnsupportedEscape, p.parse({literal}));"
            )
        elif row["expected"]:
            row["zig_standalone"] = "accepts"
            assertions.append(f"_ = try p.parse({literal});")
        else:
            row["zig_standalone"] = "rejects"
            assertions.append(
                f"try std.testing.expectError(error.InvalidSyntax, p.parse({literal}));"
            )
    assertions.append("}")
    source = Path(__file__).resolve().parent.parent / "zig-browser-style/src/color_scheme.zig"
    with tempfile.TemporaryDirectory(prefix="zig-color-scheme-") as dirpath:
        probe = Path(dirpath) / "projection.zig"
        probe.write_text("\n".join(assertions) + "\n")
        subprocess.run(
            [args.zig.resolve(), "test", "--cache-dir", Path(dirpath) / "cache",
             "--dep", "color", f"-Mroot={probe}", f"-Mcolor={source}"], check=True,
        )
    print(json.dumps(dict(wpt_revision=WPT_PIN, fixture_sha256=fixture_sha256,
                          chromium_version=browser_version, rows=rows), indent=2))


if __name__ == "__main__":
    main()
