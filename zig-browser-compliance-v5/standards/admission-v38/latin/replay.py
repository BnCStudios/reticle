#!/usr/bin/env python3
"""Replay registered Latin-UTF8 placements from two pinned trusted font faces."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

PINS = {
    "Regular": "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "Bold": "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}


def main():
    here = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source-root", type=Path, default=next(p for p in here.parents if (p / "zig-browser-style").is_dir()))
    p.add_argument("--font-dir", type=Path, default=Path("/usr/share/fonts/truetype/noto"))
    p.add_argument("--zig", default="zig")
    p.add_argument("--json", type=Path, required=True)
    a = p.parse_args()
    zig = shutil.which(a.zig)
    if zig is None:
        p.error("Zig executable not found")
    root = a.source_root.resolve()
    backend = root / "zig-browser-style/src/browser_font_backend.zig"
    with tempfile.TemporaryDirectory(prefix="latin-oracle-") as folder:
        tmp = Path(folder)
        for face, expected in PINS.items():
            name = f"NotoSans-{face}.ttf"
            data = (a.font_dir / name).read_bytes()
            digest = hashlib.sha256(data).hexdigest()
            if digest != expected:
                p.error(f"{face}: SHA-256 {digest} != {expected}")
            (tmp / name).write_bytes(data)
        shutil.copyfile(here / "provider.zig", tmp / "provider.zig")
        subprocess.run([
            zig, "test", "-OReleaseSafe",
            "--dep", "backend", f"-Mroot={tmp / 'provider.zig'}",
            "--dep", "intake", f"-Mbackend={backend}",
            "--dep", "dom", "--dep", "cascade", "--dep", "layout",
            f"-Mintake={root / 'zig-browser-css-intake/src/intake.zig'}",
            f"-Mdom={root / 'zig-headless/src/dom.zig'}",
            f"-Mcascade={root / 'zig-browser-style/src/cascade.zig'}",
            f"-Mlayout={root / 'zig-browser-layout/layout.zig'}",
        ], check=True)
    report = {
        "schema": 1, "native_passed": True, "font_sha256": PINS,
        "zig": subprocess.check_output([zig, "version"], text=True).strip(),
        "backend_sha256": hashlib.sha256(backend.read_bytes()).hexdigest(),
        "font_px": 20, "regular_fixture": "Café Noël ẞ",
        "regular_glyph_ids": [38, 68, 73, 171, 3, 49, 82, 173, 79, 3, 1973],
        "regular_hmtx_advances": [632, 561, 344, 564, 260, 760, 605, 564, 258, 260, 709],
        "bold_e_acute_advance_64": 756,
        "legacy_ascii_page_provider_unchanged": True,
    }
    a.json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
