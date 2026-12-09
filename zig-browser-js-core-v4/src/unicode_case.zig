//! Unicode 15.1 Default Case Conversion (not locale-sensitive).
const std = @import("std");
const data = @import("unicode_case_data.zig");
pub const Direction = enum { lower, upper };
pub const Error = error{ InvalidEncoding, Bounds };

fn inRanges(ranges: []const data.Range, cp: u21) bool {
    var left: usize = 0;
    var right = ranges.len;
    while (left < right) {
        const mid = left + (right - left) / 2;
        const r = ranges[mid];
        if (cp < r.first) right = mid else if (cp > r.last) left = mid + 1 else return true;
    }
    return false;
}

fn mapped(table: []const data.Mapping, cp: u21) ?data.Mapping {
    var left: usize = 0;
    var right = table.len;
    while (left < right) {
        const mid = left + (right - left) / 2;
        const item = table[mid];
        if (cp < item.from) right = mid else if (cp > item.from) left = mid + 1 else return item;
    }
    return null;
}

fn push(out: []u8, used: *usize, cp: u21) Error!void {
    var sequence: [4]u8 = undefined;
    const n = std.unicode.wtf8Encode(cp, &sequence) catch return error.InvalidEncoding;
    if (n > out.len - used.*) return error.Bounds;
    @memcpy(out[used.*..][0..n], sequence[0..n]);
    used.* += n;
}

pub fn convert(input: []const u8, output: []u8, direction: Direction) Error!usize {
    const view = std.unicode.Wtf8View.init(input) catch return error.InvalidEncoding;
    var it = view.iterator();
    var prior_cased = false;
    var used: usize = 0;
    const table: []const data.Mapping = if (direction == .lower) &data.lower else &data.upper;
    while (it.nextCodepoint()) |cp| {
        if (direction == .lower and cp == 0x03a3 and prior_cased and !followingCased(it)) {
            try push(output, &used, 0x03c2);
        } else if (mapped(table, cp)) |item| {
            for (item.to[0..item.len]) |next| try push(output, &used, next);
        } else try push(output, &used, cp);
        if (!inRanges(&data.case_ignorable, cp)) prior_cased = inRanges(&data.cased, cp);
    }
    return used;
}

fn followingCased(iterator: std.unicode.Wtf8Iterator) bool {
    var rest = iterator;
    while (rest.nextCodepoint()) |cp| {
        if (!inRanges(&data.case_ignorable, cp)) return inRanges(&data.cased, cp);
    }
    return false;
}

test "default case uses unconditional expansion and contextual final sigma" {
    var out: [64]u8 = undefined;
    var n = try convert("ΟΣ ΣΑ AΣ́! İ", &out, .lower);
    try std.testing.expectEqualStrings("ος σα aς́! i̇", out[0..n]);
    n = try convert("Straße ﬃ 𐐨", &out, .upper);
    try std.testing.expectEqualStrings("STRASSE FFI 𐐀", out[0..n]);
    n = try convert("\xed\xa0\x80 A", &out, .lower);
    try std.testing.expectEqualStrings("\xed\xa0\x80 a", out[0..n]);
    try std.testing.expectError(error.Bounds, convert("ß", out[0..1], .upper));
    try std.testing.expectError(error.InvalidEncoding, convert("\xed\xa0", &out, .lower));
}
