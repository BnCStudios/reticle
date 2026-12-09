#!/usr/bin/env python3
"""Generate a closed bidi-safe P* repertoire from UnicodeData via Python.

Pinned to Unicode 15.0.0 here; update with an explicit new holdout and audit.
This file is a test/build-time convenience, not a runtime dependency.
"""
from pathlib import Path
import argparse
import unicodedata as u

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    a=p.parse_args()
    assert u.unidata_version=="15.0.0",u.unidata_version
    ranges=[]
    for cp in range(128,0x110000):
        c=chr(cp)
        category=u.category(c)
        if not category.startswith("P") or u.bidirectional(c) not in {"L","ON","CS","ET"}:
            continue
        kind={"Ps":"opening","Pd":"dash"}.get(category,"other")
        if ranges and ranges[-1][1]+1==cp and ranges[-1][2]==kind:
            lower,_,_=ranges.pop()
        else:
            lower=cp
        ranges.append((lower,cp,kind))
    source="""//! Generated from UCD 15.0.0 General_Category and Bidi_Class.
//! Neutral, left and simple weak punctuation only. This does not imply
//! glyph availability, Arabic/bidi shaping, or all Unicode P*.
pub const Kind = enum { opening, dash, other };
const Range = struct { first: u21, last: u21, kind: Kind };
const ranges = [_]Range{
"""
    for lower,upper,kind in ranges:
        source+=f"    .{{ .first = 0x{lower:04x}, .last = 0x{upper:04x}, .kind = .{kind} }},\n"
    source+="""};

pub fn directPunctuation(cp: u21) ?Kind {
    var lo: usize = 0;
    var hi: usize = ranges.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const item = ranges[mid];
        if (cp < item.first) hi = mid else if (cp > item.last) lo = mid + 1 else return item.kind;
    }
    return null;
}

const std = @import("std");
test "punctuation range data stays ordered, disjoint, and excludes bidi/combining controls" {
    for (ranges[1..], ranges[0..ranges.len-1]) |next, prev| {
        try std.testing.expect(prev.last < next.first);
        try std.testing.expect(next.first <= next.last);
    }
    try std.testing.expectEqual(Kind.other, directPunctuation(0x0964).?); // danda
    try std.testing.expectEqual(Kind.opening, directPunctuation(0x3008).?);
    try std.testing.expectEqual(Kind.dash, directPunctuation(0x2014).?);
    for ([_]u21{ 0x301, 0x5c0, 0x61b, 0x200f, 0x202e, 0x2067, 0xfe0f, 0x4e00 }) |cp|
        try std.testing.expectEqual(null, directPunctuation(cp));
}
"""
    a.output.write_text(source)
    print(len(ranges), "ranges /", sum(b-a+1 for a,b,_ in ranges),"non-ASCII punctuation scalars")

if __name__=="__main__":
    main()
