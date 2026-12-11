//! A proof-only mixed inline geometry tape; publication belongs to source/paint owner.
const std = @import("std");
pub const Role = enum { inter_regular, mono_regular };
pub const Span = struct { role: Role, text: []const u8 };
pub const Strut = struct { above: u32, below: u32, ascent: u32, descent: u32 };

pub fn intrinsic(metrics: anytype, source: []const Span, pad: u32) ![2]u32 {
    var tape: [256]u8 = undefined;
    var count: usize = 0;
    for (source) |part| {
        if (part.text.len == 0 or part.text.len > tape.len - count) return error.UnprovedMetric;
        @memcpy(tape[count..][0..part.text.len], part.text);
        count += part.text.len;
    }
    if (count == 0) return error.UnprovedMetric;
    const max = try measurePart(metrics, source, 0, count, pad);
    var min: u32 = 0;
    var start: usize = 0;
    for (1..count + 1) |end| if (end == count or tape[end] == ' ') {
        if (end == start) return error.UnprovedMetric;
        min = @max(min, try measurePart(metrics, source, start, end, pad));
        start = end + 1;
    };
    return .{ min, max };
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
    for (source) |seg| {
        if (seg.text.len == 0 or seg.text.len > tape.len - n or (seg.role != .mono_regular and seg.role != .inter_regular)) return error.UnprovedMetric;
        for (seg.text) |ch| if (!std.ascii.isAlphanumeric(ch) and (seg.role == .mono_regular or (ch != ' ' and ch != '.' and ch != ','))) return error.UnprovedMetric;
        @memcpy(tape[n..][0..seg.text.len], seg.text);
        n += seg.text.len;
    }
    if (n == 0 or tape[0] == ' ' or tape[n - 1] == ' ' or std.mem.indexOf(u8, tape[0..n], "  ") != null) return error.UnprovedMetric;
    const body = try metrics.strut(.inter_regular, line);
    const mono = try metrics.strut(.mono_regular, line);
    var out: Para = .{ .count = 0, .used = 0, .height = 0, .lines = undefined, .boxes = undefined };
    var start: usize = 0;
    while (start < n) {
        if (out.count == out.lines.len) return error.UnprovedMetric;
        const chosen = chosen: {
            var best: ?struct { end: usize, w: u32 } = null;
            for (start + 1..n + 1) |end| {
                if (end != n and tape[end] != ' ') continue;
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
        start = chosen.end + @intFromBool(chosen.end < n);
    }
    return out;
}
