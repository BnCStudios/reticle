//! Block contribution from normal prose, using actual candidate-run shapes.
const std = @import("std");
const guard = error.UnprovedLongProse;
pub const Line = struct { start: u16, end: u16, width64: u32 };
pub const Used = struct { lines: [16]Line, count: u8, block64: u32 };
fn isAllowed(cp: u21) bool {
    return cp == 0x00a9 or cp == 0x2019 or cp == 0x2014 or cp == 0xa0 or cp == ':' or cp == '?' or cp == ' ' or cp == '.' or cp == ',' or cp == '\'' or cp == '-' or
        (cp < 128 and std.ascii.isAlphanumeric(@intCast(cp)));
}
fn soft(raw: []const u8, end: usize) bool {
    if (end == raw.len or raw[end] == ' ') return true;
    const dash = "—";
    const before = end >= dash.len and std.mem.endsWith(u8, raw[0..end], dash);
    const after = std.mem.startsWith(u8, raw[end..], dash);
    if (!(before and after) and ((before and raw[end] != ' ') or (after and end > 0 and raw[end - 1] != ' '))) return true;
    return end > 1 and raw[end - 1] == '-' and std.ascii.isAlphabetic(raw[end - 2]) and std.ascii.isAlphabetic(raw[end]);
}
fn validate(raw: []const u8) !void {
    if (raw.len == 0 or raw.len > 1024 or raw[0] == ' ' or raw[raw.len - 1] == ' ' or
        std.mem.indexOf(u8, raw, "  ") != null) return guard;
    var utf8 = (std.unicode.Utf8View.init(raw) catch return guard).iterator();
    while (utf8.nextCodepoint()) |cp| if (!isAllowed(cp)) return guard;
}
/// Largest actual unbreakable authored segment under the same normal wrap
/// policy as place. In particular an intra-number full stop stays attached.
pub fn minContent(shaper: anytype, raw: []const u8) !u32 {
    try validate(raw);
    var start: usize = 0;
    var largest: u32 = 0;
    for (1..raw.len + 1) |end| {
        if (!soft(raw, end)) continue;
        if (end < start) return guard;
        if (end == start) continue;
        if (end - start > 256) return guard;
        const width = try shaper.advance64(raw[start..end]);
        if (width == 0 or width > 4096 * 64) return guard;
        largest = @max(largest, width);
        start = nextLine(raw, end);
    }
    if (start != raw.len or largest == 0) return guard;
    return largest;
}
fn nextLine(raw: []const u8, end: usize) usize {
    return end + @intFromBool(end < raw.len and raw[end] == ' ');
}
pub fn place(shaper: anytype, raw: []const u8, inline64: u32, strut64: u32) !Used {
    try validate(raw);
    if (inline64 == 0 or inline64 > 4096 * 64 or strut64 == 0 or strut64 > 512 * 64) return guard;
    var out: Used = .{ .lines = undefined, .count = 0, .block64 = 0 };
    var begin: usize = 0;
    while (begin < raw.len) {
        if (out.count == out.lines.len) return guard;
        var best: ?Line = null;
        for (begin + 1..raw.len + 1) |end| {
            if (!soft(raw, end)) continue;
            if (end - begin > 256) return guard;
            const w = try shaper.advance64(raw[begin..end]);
            if (w == 0) return guard;
            if (w > inline64) break;
            best = .{ .start = @intCast(begin), .end = @intCast(end), .width64 = w };
        }
        const line = best orelse return guard;
        out.lines[out.count] = line;
        out.count += 1;
        out.block64 += strut64;
        begin = nextLine(raw, line.end);
    }
    return out;
}
const Fixed = struct {
    fn advance64(_: Fixed, raw: []const u8) !u32 {
        return @as(u32, @intCast(std.unicode.utf8CountCodepoints(raw) catch return guard)) * 64;
    }
};
test "retains authored smart apostrophe, wrap opportunities and exact source byte bounds" {
    const raw = "You’re not alone. Two million developers";
    const used = try place(Fixed{}, raw, 18 * 64, 30 * 64);
    try std.testing.expectEqual(@as(u8, 3), used.count);
    try std.testing.expectEqualStrings("You’re not alone.", raw[used.lines[0].start..used.lines[0].end]);
    try std.testing.expectEqual(@as(u32, 90 * 64), used.block64);
    try std.testing.expectError(guard, place(Fixed{}, "not  collapsed", 3000, 80));
}
test "prose min-content and fit preserve version decimals and discover true word bounds" {
    const raw = "Release React 19.3";
    try std.testing.expectEqual(@as(u32, 7 * 64), try minContent(Fixed{}, raw));
    const version = "19.3";
    try std.testing.expectEqual(@as(u32, 4 * 64), try minContent(Fixed{}, version));
    try std.testing.expectError(guard, place(Fixed{}, version, 3 * 64, 30 * 64));
    try std.testing.expectEqual(@as(u8, 1), (try place(Fixed{}, version, 4 * 64, 30 * 64)).count);
    try std.testing.expectEqual(@as(u32, 15 * 64), try minContent(Fixed{}, "Additional Vulnerabilities in RSC"));
    try std.testing.expectEqual(@as(u32, 8 * 64), try minContent(Fixed{}, "source-preserve"));
    try std.testing.expectError(guard, minContent(Fixed{}, "two  spaces"));
    try std.testing.expectError(guard, minContent(Fixed{}, "Needs\tnormalization"));
}
