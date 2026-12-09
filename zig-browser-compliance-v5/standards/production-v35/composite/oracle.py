#!/usr/bin/env python3
"""Replay the local Noto Sans Regular/Bold SFNT outline oracle (fontTools 4.61.1)."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

import fontTools
from fontTools.pens.basePen import BasePen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

PINNED = {
    "Regular": "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d",
    "Bold": "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5",
}
SAMPLES = "ÀáäãâåçÈéêëíñóöøúüÝÿÆœ"


class Pen(BasePen):
    def __init__(self, glyf):
        super().__init__(None)
        self.glyf = glyf
        self.commands = []
        self.exact = True

    def write(self, tag, *points):
        values = [n * 2 for p in points for n in p]
        self.exact &= all(v == int(v) for v in values)
        self.commands.append(struct.pack(">Biiii", tag, *([int(v) for v in values] + [0] * 4)[:4]))

    def _moveTo(self, p):
        self.write(0, p)

    def _lineTo(self, p):
        self.write(1, p)

    def _qCurveToOne(self, p, q):
        self.write(2, p, q)

    def _closePath(self):
        self.write(3)

    def addComponent(self, name, transform):
        self.glyf[name].draw(TransformPen(self, transform), self.glyf)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def generate(face, source, tmp):
    data = source.read_bytes()
    digest = sha(data)
    if digest != PINNED[face]:
        raise ValueError(f"{face}: expected pinned {PINNED[face]}, got {digest}")
    target = tmp / f"NotoSans-{face}.ttf"
    target.write_bytes(data)
    with TTFont(target) as font:
        glyf = font["glyf"]
        order = font.getGlyphOrder()
        names = font.getBestCmap()
        expected = bytearray()
        rejected = set()
        stats = dict(glyphs=len(order), simple=0, empty=0, exact_composite=0, commands=0)
        for name in order:
            pen = Pen(glyf)
            glyph = glyf[name]
            glyph.draw(pen, glyf)
            if not pen.exact:
                if not glyph.isComposite():
                    raise ValueError(f"{face}/{name}: unexpected simple-glyph precision gap")
                expected.extend(struct.pack(">H", 65535))
                rejected.add(name)
                continue
            expected.extend(struct.pack(">H", len(pen.commands)))
            expected.extend(b"".join(pen.commands))
            stats["commands"] += len(pen.commands)
            stats["exact_composite" if glyph.isComposite() else "simple" if pen.commands else "empty"] += 1
        (tmp / f"{face}.expected").write_bytes(expected)
        return {
            **stats,
            "finer_precision_refusals": len(rejected),
            "font_sha256": digest,
            "expected_stream_sha256": sha(expected),
            "spot_checks": {c: names[ord(c)] not in rejected for c in SAMPLES},
        }


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", default="zig")
    parser.add_argument("--source-dir", type=Path, default=here.parents[1] / "zig-browser-style/src")
    parser.add_argument("--font-dir", type=Path, default=Path("/usr/share/fonts/truetype/noto"))
    parser.add_argument("--json", type=Path, required=True)
    args = parser.parse_args()
    if fontTools.__version__ != "4.61.1":
        raise ValueError(f"fontTools 4.61.1 required, got {fontTools.__version__}")
    zig = shutil.which(args.zig)
    if zig is None:
        raise ValueError(f"Zig unavailable: {args.zig}")
    zig = str(Path(zig).resolve())
    with tempfile.TemporaryDirectory(prefix="sfnt-composite-oracle-") as folder:
        tmp = Path(folder)
        shutil.copyfile(here / "oracle.zig", tmp / "oracle.zig")
        for source in ["sfnt_outline.zig", "sfnt_metrics.zig"]:
            shutil.copyfile(args.source_dir / source, tmp / source)
        faces = {face: generate(face, args.font_dir / f"NotoSans-{face}.ttf", tmp) for face in PINNED}
        version = subprocess.check_output([zig, "version"], text=True).strip()
        env = {**os.environ}
        env.setdefault("ZIG_GLOBAL_CACHE_DIR", str(tmp / "cache"))
        subprocess.run([zig, "test", "-OReleaseSafe", "oracle.zig"], cwd=tmp, env=env, check=True)
    report = {
        "schema": 1,
        "zig": version,
        "fonttools": fontTools.__version__,
        "profile": "trusted local default-position unhinted TrueType; exact doubled design-unit geometry",
        "native_passed": True,
        "faces": faces,
    }
    args.json.write_text(json.dumps(report, indent=2, ensure_ascii=False, sort_keys=True) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
