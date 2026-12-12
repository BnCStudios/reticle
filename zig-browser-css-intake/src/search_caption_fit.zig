//! Bounded normal spaces in original inline text; independent of clip and hit.
const std = @import("std");
const list = @import("contained_preview_list.zig");
const hold = error.UnprovedSearchCaption;
fn valid(s: []const u8) bool {
    if (s.len == 0 or s.len > 160 or s[0] == ' ' or s[s.len - 1] == ' ' or std.mem.indexOf(u8, s, "  ") != null) return false;
    var bracket = false;
    for (s, 0..) |b, i| switch (b) {
        'a'...'z', 'A'...'Z', '0'...'9' => {},
        ' ' => if (bracket) return false,
        ':', '.', ',' => if (i == 0 or !std.ascii.isAlphanumeric(s[i - 1]) or (i + 1 < s.len and s[i + 1] != ' ')) return false,
        '(' => {
            if (bracket or i == 0 or s[i - 1] != ' ') return false;
            bracket = true;
        },
        ')' => {
            if (!bracket or !std.ascii.isDigit(s[i - 1]) or (i + 1 < s.len and s[i + 1] != ' ')) return false;
            bracket = false;
        },
        else => return false,
    };
    return !bracket;
}
pub fn minContent(shape: anytype, text: []const u8) !u32 {
    if (!valid(text)) return hold;
    var words = std.mem.splitScalar(u8, text, ' ');
    var largest: u32 = 0;
    while (words.next()) |word| {
        const width = try shape.advance64(word);
        if (width == 0 or width > 1024 * 64) return hold;
        largest = @max(largest, width);
    }
    return largest;
}
pub fn wrap(shape: anytype, text: []const u8, offer: u32) !list.Caption.Band {
    if (!valid(text) or offer == 0 or offer > 1024 * 64) return hold;
    var result: list.Caption.Band = .{};
    var start: usize = 0;
    while (start < text.len) {
        if (result.count == result.advances.len) return hold;
        var last: usize = start;
        var advance: u32 = 0;
        for (start + 1..text.len + 1) |end| {
            if (end != text.len and text[end] != ' ') continue;
            const width = try shape.advance64(text[start..end]);
            if (width == 0) return hold;
            if (width > offer) break;
            last = end;
            advance = width;
        }
        if (last == start) return hold;
        result.advances[result.count] = @intCast(advance);
        result.count += 1;
        start = last + @intFromBool(last != text.len);
    }
    return result;
}
