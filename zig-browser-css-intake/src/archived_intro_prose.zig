//! A proof-only mixed inline geometry tape; publication belongs to source/paint owner.
const std = @import("std");
pub const Role = enum { inter_regular, mono_regular };
pub const Span = struct { role: Role, text: []const u8 };
pub const Strut = struct { above: u32, below: u32, ascent: u32, descent: u32 };

/// Stock ordinary prose spaces are the only wrap points in this bounded
/// formatter. A zero-argument ASCII identifier call in an inline code span
/// is one atom; it cannot be split or replaced with the bare identifier.
pub fn completeSourceSpan(role: Role, text: []const u8) bool {
    if (text.len == 0) return false;
    const body = if (role == .mono_regular and std.mem.endsWith(u8, text, "()")) text[0 .. text.len - 2] else text;
    if (body.len == 0) return false;
    var index: usize = 0;
    while (index < body.len) {
        const ch = body[index];
        if (std.ascii.isAlphanumeric(ch)) {
            index += 1;
            continue;
        }
        if (role == .mono_regular) return false;
        if (ch == ' ' or ch == '.' or ch == ',' or ch == '?' or
            (ch == '-' and index > 0 and index + 1 < body.len and
                std.ascii.isAlphabetic(body[index - 1]) and std.ascii.isAlphabetic(body[index + 1])))
        {
            index += 1;
            continue;
        }
        if (index > 0 and body.len - index > "’".len and std.mem.startsWith(u8, body[index..], "’") and
            std.ascii.isAlphabetic(body[index - 1]) and std.ascii.isAlphabetic(body[index + "’".len]))
        {
            index += "’".len;
            continue;
        }
        return false;
    }
    return true;
}

pub fn intrinsic(metrics: anytype, source: []const Span, pad: u32) ![2]u32 {
    var tape: [256]u8 = undefined;
    var count: usize = 0;
    for (source) |part| {
        if (part.text.len > tape.len - count or !completeSourceSpan(part.role, part.text)) return error.UnprovedMetric;
        @memcpy(tape[count..][0..part.text.len], part.text);
        count += part.text.len;
    }
    if (count == 0) return error.UnprovedMetric;
    const max = try measurePart(metrics, source, 0, count, pad);
    var min: u32 = 0;
    var start: usize = 0;
    for (1..count + 1) |end| if (end == count or softBoundary(tape[0..count], end)) {
        if (end == start) return error.UnprovedMetric;
        min = @max(min, try measurePart(metrics, source, start, end, pad));
        start = end + @intFromBool(end < count and tape[end] == ' ');
    };
    return .{ min, max };
}
pub fn softBoundary(raw: []const u8, cut: usize) bool {
    if (cut == 0 or cut >= raw.len) return false;
    if (raw[cut] == ' ') return true;
    return cut >= 2 and raw[cut - 1] == '-' and
        std.ascii.isAlphabetic(raw[cut - 2]) and std.ascii.isAlphabetic(raw[cut]);
}
pub const Run = struct { span: usize, x: u32, y: i32, width: u32, height: u32 };
pub const Line = struct { start: usize, end: usize, width: u32, y: u32, x: u32, base: u32, height: u32 };
pub const Para = struct { height: u32, lines: [8]Line, count: usize, boxes: [3]Run, used: usize };
fn measurePart(metrics: anytype, source: []const Span, start: usize, end: usize, pad: u32) !u32 {
    var total: u32 = 0;
    var at: usize = 0;
    for (source) |seg| {
        const stop = at + seg.text.len;
        if (at < end and stop > start) {
            const a = @max(at, start) - at;
            const b = @min(stop, end) - at;
            if (seg.role == .mono_regular and (a != 0 or b != seg.text.len)) return error.InvalidCodeBreak;
            total += try metrics.width(seg.role, seg.text[a..b]);
            if (seg.role == .mono_regular) total += pad * 2;
        }
        at = stop;
    }
    return total;
}
pub fn format(metrics: anytype, width: u32, line: u32, pad: u32, vpad: u32, center: bool, source: []const Span) !Para {
    if (width > 262144 or width == 0 or pad > 1024 or vpad > 1024 or source.len > 16 or line > 4096) return error.UnprovedMetric;
    var tape: [256]u8 = undefined;
    var n: usize = 0;
    var contains_mono = false;
    for (source) |seg| {
        if (seg.text.len == 0 or seg.text.len > tape.len - n or (seg.role != .mono_regular and seg.role != .inter_regular)) return error.UnprovedMetric;
        if (!completeSourceSpan(seg.role, seg.text)) return error.UnprovedMetric;
        @memcpy(tape[n..][0..seg.text.len], seg.text);
        n += seg.text.len;
        contains_mono = contains_mono or seg.role == .mono_regular;
    }
    if (n == 0 or tape[0] == ' ' or tape[n - 1] == ' ' or std.mem.indexOf(u8, tape[0..n], "  ") != null) return error.UnprovedMetric;
    const body = try metrics.strut(.inter_regular, line);
    const mono = if (contains_mono) try metrics.strut(.mono_regular, line) else body;
    var out: Para = .{ .count = 0, .used = 0, .height = 0, .lines = undefined, .boxes = undefined };
    var start: usize = 0;
    while (start < n) {
        if (out.count == out.lines.len) return error.UnprovedMetric;
        const chosen = chosen: {
            var best: ?struct { end: usize, w: u32 } = null;
            for (start + 1..n + 1) |end| {
                if (end != n and !softBoundary(tape[0..n], end)) continue;
                const w = try measurePart(metrics, source, start, end, pad);
                if (w > width) break;
                best = .{ .end = end, .w = w };
            }
            break :chosen best orelse return error.UnprovedMetric;
        };
        const x = if (center) (width - chosen.w) / 2 else 0;
        var at: usize = 0;
        var above = body.above;
        var below = body.below;
        for (source, 0..) |seg, i| {
            const stop = at + seg.text.len;
            if (seg.role == .mono_regular and at >= start and stop <= chosen.end) {
                above = @max(above, mono.above);
                below = @max(below, mono.below);
                if (out.used == out.boxes.len or above != body.above) return error.UnprovedMetric;
                const pen = if (at == start) 0 else try measurePart(metrics, source, start, at, pad);
                out.boxes[out.used] = .{
                    .span = i,
                    .x = x + pen,
                    .y = @as(i32, @intCast(out.height + above)) - @as(i32, @intCast(mono.ascent + vpad)),
                    .width = try measurePart(metrics, source, at, stop, pad),
                    .height = mono.ascent + mono.descent + 2 * vpad,
                };
                out.used += 1;
            }
            at = stop;
        }
        out.lines[out.count] = .{ .start = start, .end = chosen.end, .width = chosen.w, .x = x, .y = out.height, .base = out.height + above, .height = above + below };
        out.count += 1;
        out.height += above + below;
        start = chosen.end + @intFromBool(chosen.end < n and tape[chosen.end] == ' ');
    }
    return out;
}

test "question prose and a zero-argument code call are retained at the source boundary" {
    const M = struct {
        fn width(_: @This(), _: Role, text: []const u8) !u32 {
            return @intCast(text.len * 4);
        }
        fn strut(_: @This(), _: Role, _: u32) !Strut {
            return .{ .above = 6, .below = 4, .ascent = 5, .descent = 2 };
        }
    };
    const source: [3]Span = .{
        .{ .role = .inter_regular, .text = "Try " },
        .{ .role = .mono_regular, .text = "map()" },
        .{ .role = .inter_regular, .text = "? Then read." },
    };
    try std.testing.expectEqual([2]u32{ 26, 86 }, try intrinsic(M{}, &source, 1));
    const para = try format(M{}, 27, 10, 1, 0, false, &source);
    try std.testing.expectEqual(@as(usize, 4), para.count);
    try std.testing.expectEqual(@as(usize, 1), para.used);
    try std.testing.expectEqual(@as(u32, 22), para.boxes[0].width);
    try std.testing.expectEqual(@as(usize, 4), para.lines[1].start);
    try std.testing.expectEqual(@as(usize, 10), para.lines[1].end);
    for ([_][]const u8{ "map(.)", "()", "map(1)", "map ()", "map()tail", "map()()" }) |invalid|
        try std.testing.expect(!completeSourceSpan(.mono_regular, invalid));
}

test "plain source does not request a nonexistent monospace strut" {
    const M = struct {
        fn width(_: @This(), role: Role, text: []const u8) !u32 {
            if (role != .inter_regular) return error.UnexpectedInlineCode;
            return @intCast(text.len * 4);
        }
        fn strut(_: @This(), role: Role, _: u32) !Strut {
            if (role != .inter_regular) return error.UnexpectedInlineCode;
            return .{ .above = 6, .below = 4, .ascent = 5, .descent = 2 };
        }
    };
    const source = [_]Span{.{ .role = .inter_regular, .text = "Try it? Then read." }};
    const para = try format(M{}, 34, 10, 0, 0, false, &source);
    try std.testing.expectEqual(@as(usize, 3), para.count);
    try std.testing.expectEqual(@as(usize, 0), para.used);
    try std.testing.expectEqual(@as(u32, 30), para.height);
}

test "authored ASCII compounds can wrap after their visible hyphen, not erase it" {
    const M = struct {
        fn width(_: @This(), _: Role, text: []const u8) !u32 {
            return @intCast(text.len);
        }
        fn strut(_: @This(), _: Role, _: u32) !Strut {
            return .{ .above = 6, .below = 4, .ascent = 5, .descent = 2 };
        }
    };
    const whole: []const Span = &.{.{ .role = .inter_regular, .text = "a full-stack app" }};
    try std.testing.expectEqual([2]u32{ 5, 16 }, try intrinsic(M{}, whole, 0));
    const lines = try format(M{}, 7, 10, 0, 0, false, whole);
    try std.testing.expectEqual(@as(usize, 3), lines.count);
    try std.testing.expectEqual(@as(usize, 7), lines.lines[0].end);
    try std.testing.expectEqual(@as(usize, 7), lines.lines[1].start);
    try std.testing.expect(completeSourceSpan(.inter_regular, "It doesn’t prescribe."));
    try std.testing.expect(!completeSourceSpan(.inter_regular, "It ’does."));
}
