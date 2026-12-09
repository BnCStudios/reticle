"""Project selector-string rows from pinned WPT; do not execute its scripts."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright

REVISION = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
FIXTURE = "css/selectors/parsing/parse-not.html"
FIXTURE_SHA = "3ff2b8ec0e121b68ea9627cfb79c2fc9cd032b8453067ac91f288f0bf55ef86d"
CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"

def main():
    parser = ArgumentParser(description=__doc__)
    for key in ("wpt", "chromium", "zig", "output"):
        parser.add_argument("--" + key, type=Path, required=True)
    args = parser.parse_args()
    path = (args.wpt / FIXTURE)
    fixture = path.read_bytes()
    assert sha256(fixture).hexdigest() == FIXTURE_SHA
    assert sha256(args.chromium.read_bytes()).hexdigest() == CHROMIUM_SHA
    rows = [
        {"selector": value, "upstream_valid": kind == "valid"}
        for kind, value in re.findall(r"test_(valid|invalid)_selector\(\s*'([^']+)'", fixture.decode())
    ]
    assert len(rows) == 26
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=str(args.chromium.resolve()),
                                    chromium_sandbox=True, args=["--disable-background-networking"])
        page = browser.new_page(offline=True, java_script_enabled=False)
        checks = page.evaluate("vs=>vs.map(v=>CSS.supports('selector('+v+')'))",
                               [r["selector"] for r in rows])
        version = browser.version
    lines = ['const std=@import("std");', 'const c=@import("cascade");',
             'test "audit outcomes for frozen WPT selector strings" {']
    for row, supported in zip(rows, checks, strict=True):
        row["chromium_accepts"] = supported
        # Only this one valid WPT row is inside the exact single-attribute
        # compound lane. We do not equate other native refusals with reported
        # CSSOM parser rejection of syntactically invalid selectors.
        admitted = row["selector"] == "button:not([disabled])"
        row["native"] = "admits" if admitted else "not_admitted"
        row["native_in_profile"] = admitted
        lines.append("try std.testing.expectEqual(" + str(admitted).lower() +
                     ",c.isSupportedElementCompoundSelector(" + json.dumps(row["selector"]) + "));")
    lines.append("}")
    root = next(parent for parent in Path(__file__).resolve().parents
                if (parent / "zig-browser-style/src/cascade.zig").is_file())
    with TemporaryDirectory(prefix="v40-selector-") as temp:
        h = Path(temp) / "probe.zig"
        h.write_text("\n".join(lines))
        subprocess.run([args.zig.resolve(), "test", "-O", "ReleaseSafe", "--cache-dir", Path(temp)/"cache",
                        "--dep", "cascade", f"-Mroot={h}",
                        f"-Mcascade={root}/zig-browser-style/src/cascade.zig"], check=True)
    args.output.write_text(json.dumps(dict(
        scope="All literal selector rows inventoried; one exact in-profile positive WPT selector projection. No WPT JavaScript executed; other refusals not counted as parsing passes. This does not test hover dynamics.",
        wpt_revision=REVISION, source=FIXTURE, sha256=FIXTURE_SHA, chromium=version,
        chromium_sha256=CHROMIUM_SHA, rows=rows),indent=2)+"\n")
if __name__ == "__main__":
    main()
