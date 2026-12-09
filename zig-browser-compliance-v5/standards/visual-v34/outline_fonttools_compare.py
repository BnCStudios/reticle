"""Rebuild the pinned simple-outline oracle independently; no font is packaged."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory
from fontTools import version
from fontTools.pens.basePen import BasePen
from fontTools.ttLib import TTFont

N70="89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
class SegmentPen(BasePen):
    def __init__(self, glyphs):
        super().__init__(glyphs)
        self.commands=[]
    def record(self, t, *points):
        nums=[round(n*2) for p in points for n in p]
        self.commands.append(struct.pack(">Biiii",t,*(nums+[0]*(4-len(nums)))))
    def _moveTo(self,p):self.record(0,p)
    def _lineTo(self,p):self.record(1,p)
    def _qCurveToOne(self,p1,p2):self.record(2,p1,p2)
    def _closePath(self):self.record(3)
    def _endPath(self):raise ValueError("Unexpected open contour")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for field in ("font","zig","out"):
        p.add_argument("--"+field,type=Path,required=True)
    a=p.parse_args()
    raw=a.font.read_bytes()
    assert hashlib.sha256(raw).hexdigest()==N70
    root=Path(__file__).resolve().parent
    suite=root.parents[2]/"zig-browser-style"/"src"
    expected=bytearray()
    composite=empty=simple=segments=0
    with TTFont(a.font) as f:
        glyphs=f["glyf"]
        for label in f.getGlyphOrder():
            g=glyphs[label]
            if g.isComposite():
                composite+=1
                expected.extend(struct.pack(">H",65535))
                continue
            pen=SegmentPen(f.getGlyphSet())
            g.draw(pen,glyphs)
            n=len(pen.commands)
            if n:simple+=1
            else:empty+=1
            segments+=n
            expected.extend(struct.pack(">H",n))
            for cmd in pen.commands:expected.extend(cmd)
    with TemporaryDirectory(prefix="outline-compare-") as raw_tmp:
        tmp=Path(raw_tmp)
        (tmp/"expected").write_bytes(expected)
        (tmp/"NotoSans-Regular.ttf").write_bytes(raw)
        shutil.copyfile(root/"outline_oracle.zig",tmp/"oracle.zig")
        for name in ("sfnt_outline.zig","sfnt_metrics.zig"):
            shutil.copyfile(suite/name,tmp/name)
        subprocess.run([str(a.zig.resolve()),"test",str(tmp/"oracle.zig"),"-O","ReleaseSafe","-mcpu=baseline"],check=True,timeout=90)
    result={"face_sha256":N70,"fontTools":version,"simple_glyphs":simple,"simple_segments":segments,
            "empty_glyphs":empty,"refused_composites":composite,
            "expectation_sha256":hashlib.sha256(expected).hexdigest()}
    a.out.write_text(json.dumps(result,indent=2)+"\n")
    print(json.dumps(result))
if __name__=="__main__":main()
