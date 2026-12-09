"""Replay the literal <length-percentage> rows of one exact pinned WPT via both engines."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright

WPT_PIN = "87fa1c988337be8a0629c8f78d7a89c8d29d8c32"
FIXTURE = "css/css-fonts/parsing/font-size-computed.html"
FIXTURE_SHA = "2ce7af30fe951e9aa266e76b50f6c00fcaece26911ddbab646eac3f7ba67ddd3"
CHROMIUM_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ROOT = Path(__file__).resolve().parents[3]

def sha(data):
    return hashlib.sha256(data).hexdigest()

def run():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("zig","chromium","wpt-source","output"):
        p.add_argument("--"+key,type=Path,required=True)
    a = p.parse_args()
    raw = (a.wpt_source/FIXTURE).read_bytes()
    assert sha(raw) == FIXTURE_SHA and sha(a.chromium.read_bytes()) == CHROMIUM_SHA
    rows = [{"value":v,"expected":x or v} for v,x in re.findall(
        r"^test_computed_value\('font-size', '([0-9A-Za-z %()+.*/-]+)'(?:, '([0-9.]+px)')?\);$",
        raw.decode(),re.M)]
    assert len(rows) == 6 and all(re.fullmatch(r"[0-9.]+px",r["expected"]) for r in rows)
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=str(a.chromium.resolve()),chromium_sandbox=True)
        try:
            page = browser.new_page(offline=True,java_script_enabled=False)
            page.set_content("<div style='font-size:40px'><div id=x>Target</div></div>")
            observed = page.evaluate("""rows=>rows.map(r=>{const x=document.querySelector('#x');
                x.style.fontSize=''; x.style.fontSize=r.value; return getComputedStyle(x).fontSize;})""",rows)
        finally:
            browser.close()
    code = ['const std=@import("std");','const font=@import("font_length");',
            'test "pinned literal computed projections" {']
    for row, val in zip(rows, observed, strict=True):
        row["chromium"] = val
        assert val == row["expected"],row
        code.append(f'try std.testing.expectEqual(@as(f64,{row["expected"][:-2]}),'
                    f'try (try font.parseFontSize({json.dumps(row["value"])})).evaluate('
                    '.{.parent_font_px=40,.root_font_px=16}));')
    code.append("}")
    font_parser = ROOT/"zig-browser-style/src/font_length.zig"
    with TemporaryDirectory(prefix="v37-font-size-projection-") as td:
        f = Path(td)/"projection.zig"
        f.write_text("\n".join(code)+"\n")
        subprocess.run([a.zig.resolve(),"test","-O","ReleaseSafe","-mcpu","baseline","--cache-dir",Path(td)/"cache",
                        "--dep","font_length",f"-Mroot={f}",f"-Mfont_length={font_parser}"],check=True,timeout=45)
    for row in rows:
        row["native"] = row["expected"]
    a.output.write_text(json.dumps({"scope":"Literal declarative size rows only; not an execution of the WPT HTML file",
        "wpt_revision":WPT_PIN,"fixture":FIXTURE,"fixture_sha256":FIXTURE_SHA,"chromium_sha256":CHROMIUM_SHA,
        "native_parser_sha256":sha(font_parser.read_bytes()),"rows":rows},indent=2)+"\n")
    print("6 exact pinned size-value rows matched in both engines")

if __name__ == "__main__":
    run()
