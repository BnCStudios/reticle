#!/usr/bin/env python3
"""Reject unimplemented pair positioning for a pinned face/repertoire."""
import argparse,hashlib,unicodedata as u
from pathlib import Path
from fontTools.ttLib import TTFont

FONT_PINS=("89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d","e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5")

def risks(file,pin):
    assert hashlib.sha256(file.read_bytes()).hexdigest()==pin
    f=TTFont(file)
    codes=f.getBestCmap()
    punctuation={glyph for cp,glyph in codes.items() if cp>=0x80 and u.category(chr(cp)).startswith("P") and u.bidirectional(chr(cp)) in {"L","ON","CS","ET"}}
    # Enumerate the real trusted Latin repertoire also, not WPT sequences.
    glyphs=set(codes.values())
    affected=set()
    t=f["GPOS"].table
    lookups={i for fr in t.FeatureList.FeatureRecord if fr.FeatureTag=="kern" for i in fr.Feature.LookupListIndex}
    def useful(rec):
        return rec is not None and any(getattr(rec,key,None) for key in ("XAdvance","XPlacement","YAdvance","YPlacement","XPlaDevice","YPlaDevice","XAdvDevice","YAdvDevice"))
    def check(left,right,v1,v2):
        if left in punctuation or right in punctuation:
            if useful(v1) or useful(v2): affected.add((f.getGlyphID(left)<<16)|f.getGlyphID(right))
    for idx in lookups:
        l=t.LookupList.Lookup[idx]
        for s in l.SubTable:
            if l.LookupType==8:
                assert s.Format==3
                allowed={g for cp,g in codes.items() if 32<=cp<=126 or g in punctuation or 0xA0<=cp<=0x17F or 0x1E00<=cp<=0x1EFF}
                coverages=s.BacktrackCoverage+s.InputCoverage+s.LookAheadCoverage
                assert any(not (set(c.glyphs)&allowed) for c in coverages),"reachable contextual kerning needs a model"
            else:
                assert l.LookupType==2 and s.Format in (1,2)
                for ix,left in enumerate(s.Coverage.glyphs):
                    if left not in glyphs: continue
                    if s.Format==1:
                        for pair in s.PairSet[ix].PairValueRecord:check(left,pair.SecondGlyph,pair.Value1,pair.Value2)
                    else:
                        if left in punctuation: rights=glyphs
                        else: rights=punctuation
                        by_class=s.Class1Record[s.ClassDef1.classDefs.get(left,0)].Class2Record
                        for right in rights:
                            val=by_class[s.ClassDef2.classDefs.get(right,0)]
                            check(left,right,val.Value1,val.Value2)
    return sorted(affected)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--fonts",type=Path,required=True);p.add_argument("--output",type=Path,required=True);a=p.parse_args()
    assert u.unidata_version=="15.0.0"
    txt="""//! Generated refusal pairs from the two pinned Noto Sans GPOS kern tables.
//! This is not an implementation of kerning. Guarded direct punctuation is
//! refused before layout if an applicable adjacent pair moves advance or ink.
pub fn rejects(face_id: u32, left: u16, right: u16) bool {
    const pairs: []const u32 = switch (face_id) {
        1 => &regular,
        2 => &bold,
        else => return true,
    };
    const key = (@as(u32, left) << 16) | right;
    var lo: usize = 0;
    var hi: usize = pairs.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (key < pairs[mid]) hi = mid else if (key > pairs[mid]) lo = mid + 1 else return true;
    }
    return false;
}
"""
    for key,name,pin in zip(("regular","bold"),("Regular","Bold"),FONT_PINS,strict=True):
        pairs=risks(a.fonts/("NotoSans-"+name+".ttf"),pin)
        print(name,len(pairs),"nonzero GPOS pairs with additional punctuation")
        txt+=f"const {key} = [_]u32{{\n"
        for i in range(0,len(pairs),8):
            txt+="    "+", ".join(f"0x{v:08x}" for v in pairs[i:i+8])+",\n"
        txt+="};\n"
    a.output.write_text(txt)
if __name__=="__main__":main()
