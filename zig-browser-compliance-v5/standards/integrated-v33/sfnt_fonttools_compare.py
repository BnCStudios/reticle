"""Local test-only independent oracle for two pinned fonts; no font redistribution."""
import argparse
import json
from pathlib import Path
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory

from fontTools import version
from fontTools.ttLib import TTFont

from text_metric_diff import FONT_SHAS, digest

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for flag in ("zig","regular","bold","output"):
        p.add_argument("--"+flag,type=Path,required=True)
    a=p.parse_args()
    directory=Path(__file__).resolve().parent
    source=directory.parents[2]/"zig-browser-style/src/sfnt_metrics.zig"
    records={}
    with TemporaryDirectory(prefix="zig-sfnt-dual-oracle-") as d:
        temp=Path(d)
        shutil.copyfile(source,temp/"sfnt_metrics.zig")
        shutil.copyfile(directory/"sfnt_oracle.zig",temp/"oracle.zig")
        for kind in ("regular","bold"):
            raw=getattr(a,kind).read_bytes()
            assert digest(raw)==FONT_SHAS[kind]
            target=temp/(kind.title()+".ttf")
            target.write_bytes(raw)
            with TTFont(target) as ref:
                glyph_order=ref.getGlyphOrder()
                cmap=ref.getBestCmap()
                assert all(cp<=65535 for cp in cmap)
                ids={label:i for i,label in enumerate(glyph_order)}
                bmp=[ids[cmap.get(i,".notdef")] for i in range(65536)]
                widths=[ref["hmtx"][name][0] for name in glyph_order]
                target.with_suffix(".cp").write_bytes(struct.pack(">65536H",*bmp))
                target.with_suffix(".advance").write_bytes(struct.pack(f">{len(widths)}H",*widths))
                records[kind]=dict(sha256=FONT_SHAS[kind],bmp=len(bmp),bmp_mapped=len(cmap),glyph_advances=len(widths),
                    units=ref["head"].unitsPerEm,ascender=ref["hhea"].ascent,descender=ref["hhea"].descent,line_gap=ref["hhea"].lineGap)
        subprocess.run([str(a.zig.resolve()),"test",str(temp/"oracle.zig"),"-O","ReleaseSafe","-mcpu=baseline"],
                       check=True,timeout=180)
    a.output.write_text(json.dumps({"scope":"Pinned local static font table comparisons only","fontTools":version,"faces":records},indent=2)+"\n")
if __name__=="__main__":
    main()
