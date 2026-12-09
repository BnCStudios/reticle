import argparse,unicodedata as u
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument("output",type=Path);a=p.parse_args();assert u.unidata_version=="15.0.0"
filtered=[]
for cp in range(128,0x110000):
    scalar=chr(cp);pair=u.normalize("NFD",scalar)
    if (u.category(scalar).startswith("L") and len(pair)==2 and pair[0].isascii() and pair[0].isalpha()
        and u.category(pair[1])=="Mn" and u.combining(pair[1]) and u.normalize("NFC",pair)==scalar):
        filtered.append((ord(pair[0])<<21 | ord(pair[1]),cp))
assert len({key for key,_ in filtered})==len(filtered)
a.output.write_text("""//! Filtered UCD 15.0.0 canonical decomposition data. This is a font
//! glyph lookup table, not a transformation of DOM text.
const Row = struct { key: u32, cp: u21 };
const rows = [_]Row{
"""+''.join(f"    .{{ .key = 0x{k:08x}, .cp = 0x{cp:04x} }},\n" for k,cp in sorted(filtered))+"""};
pub fn lookup(base: u21, mark: u21) ?u21 {
    if (base > 127) return null;
    const key = (@as(u32, base) << 21) | mark;
    var lo: usize = 0;
    var hi: usize = rows.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const row = rows[mid];
        if (key < row.key) hi = mid else if (key > row.key) lo = mid + 1 else return row.cp;
    }
    return null;
}

test "only a canonical ASCII letter with one nonspacing mark maps" {
    const std = @import("std");
    try std.testing.expectEqual(@as(?u21, 0xE0), lookup('a', 0x300));
    try std.testing.expectEqual(@as(?u21, 0xC9), lookup('E', 0x301));
    try std.testing.expectEqual(@as(?u21, 0xE7), lookup('c', 0x327));
    try std.testing.expectEqual(null, lookup('c', 0xFE0F));
    try std.testing.expectEqual(null, lookup('c', 0x034F));
    try std.testing.expectEqual(null, lookup(0xE0, 0x301));
}
""")
print(len(filtered),"canonical pairs")
