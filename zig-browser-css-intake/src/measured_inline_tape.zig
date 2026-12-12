//! Measured inline flow with explicit ordered source ownership. The
//! adapter supplies real shaped ranges from used styles. Generated
//! markers are distinct fragments, never materialized as DOM children.
const std = @import("std");
pub const max_runs = 24;
pub const max_text = 256;
pub const max_lines = 8;
pub const max_fragments = max_runs + max_lines - 1;
pub const Kind = enum { body, emphasis, code_before, code, code_after };
pub const Span = struct { source: u16, kind: Kind, bytes: []const u8 };
pub const Metrics = struct { width: u32, above: u32, below: u32 };
pub const Shape = struct { ctx: *const anyopaque, at: *const fn (*const anyopaque, Span, []const u8) ?Metrics };
pub const Fragment = struct { ordinal: u8, source: u16, kind: Kind, start: u16, end: u16, x: u32, y: u32, width: u32 };
pub const Line = struct { start: u16, end: u16, width: u32, above: u32, below: u32, block_start: u32 };
pub const Result = struct {
    lines: [max_lines]Line = undefined,
    line_count: usize = 0,
    fragment_count: usize = 0,
    fragments: [max_fragments]Fragment = undefined,
    height: u32 = 0,
};
const hold = error.UnprovedMixedInline;

const Part = struct { run: Span, lo: usize, hi: usize };
const Sum = struct { x: u32 = 0, above: u32, below: u32 };
fn local(span: Part, start: usize, end: usize) ?struct { lo: usize, hi: usize } {
    const a = @max(start, span.lo);
    const b = @min(end, span.hi);
    if (a >= b) return null;
    return .{ .lo = a - span.lo, .hi = b - span.lo };
}

fn appendMetrics(sum: *Sum, m: Metrics) !void {
    if (m.width == 0 or m.above > 4096 or m.below > 4096 or m.above + m.below == 0) return hold;
    sum.x = try std.math.add(u32, sum.x, m.width);
    sum.above = @max(sum.above, m.above);
    sum.below = @max(sum.below, m.below);
}

fn range(parts: []const Part, start: usize, end: usize, shape: Shape, body: Metrics) !Sum {
    var sum: Sum = .{ .above = body.above, .below = body.below };
    for (parts) |s| {
        const r = local(s, start, end) orelse continue;
        const m = shape.at(shape.ctx, s.run, s.run.bytes[r.lo..r.hi]) orelse return hold;
        try appendMetrics(&sum, m);
    }
    return sum;
}

fn textValid(span: Span) bool {
    const v = std.unicode.Utf8View.init(span.bytes) catch return false;
    var it = v.iterator();
    while (it.nextCodepoint()) |c| {
        if (c == ' ' or (c < 128 and std.ascii.isAlphanumeric(@intCast(c)))) continue;
        switch (span.kind) {
            .body => if (c != ',' and c != '.' and c != 0x2019) return false,
            .emphasis => if (c != '(' and c != ')' and c != ',' and c != '.') return false,
            .code => if (c != '@' and c != '/' and c != '.' and c != '<' and c != '>') return false,
            .code_before, .code_after => return false,
        }
    }
    return true;
}
fn validate(spans: []const Span) !void {
    if (spans.len == 0 or spans.len > max_runs) return hold;
    var last: ?u16 = null;
    for (spans, 0..) |s, i| {
        if (s.bytes.len == 0 or (last != null and s.source < last.?)) return hold;
        if (s.kind != .code and s.kind != .code_after and last == s.source) return hold;
        last = s.source;
        switch (s.kind) {
            .code_before => if (s.bytes.len != 1 or s.bytes[0] < '!' or s.bytes[0] > '~' or i + 2 >= spans.len or
                spans[i + 1].kind != .code or spans[i + 2].kind != .code_after or spans[i + 1].source != s.source or spans[i + 2].source != s.source)
                return hold,
            .code_after => if (s.bytes.len != 1 or s.bytes[0] < '!' or s.bytes[0] > '~' or i == 0 or spans[i - 1].kind != .code or spans[i - 1].source != s.source)
                return hold,
            .code => if (i == 0 or spans[i - 1].kind != .code_before or spans[i - 1].source != s.source or !textValid(s) or
                s.bytes[0] == ' ' or s.bytes[s.bytes.len - 1] == ' ') return hold,
            .body, .emphasis => if (!textValid(s)) return hold,
        }
    }
}

pub fn format(spans: []const Span, offer: u32, body: Metrics, shape: Shape) !Result {
    if (offer == 0 or offer > 32768 * 64 or body.above > 4096 or body.below > 4096 or body.above + body.below == 0) return hold;
    try validate(spans);
    var slots: [max_runs]Part = undefined;
    var text: [max_text]u8 = undefined;
    var n: usize = 0;
    for (spans, slots[0..spans.len]) |s, *part| {
        if (s.bytes.len > text.len - n) return hold;
        const start = n;
        @memcpy(text[n..][0..s.bytes.len], s.bytes);
        n += s.bytes.len;
        part.* = .{ .run = s, .lo = start, .hi = n };
    }
    if (n == 0 or text[0] == ' ' or text[n - 1] == ' ' or std.mem.indexOf(u8, text[0..n], "  ") != null) return hold;
    const parts = slots[0..spans.len];
    var out: Result = .{};
    var start: usize = 0;
    while (start < n) {
        if (out.line_count == max_lines) return hold;
        var best: ?struct { end: usize, sum: Sum } = null;
        for (start + 1..n + 1) |end| {
            if (end != n and (text[end] != ' ' or text[end + 1] == ',' or text[end + 1] == '.' or text[end + 1] == ')')) continue;
            const sum = try range(parts, start, end, shape, body);
            if (sum.x > offer) break;
            best = .{ .end = end, .sum = sum };
        }
        const chosen = best orelse return hold;
        const line: Line = .{ .start = @intCast(start), .end = @intCast(chosen.end), .width = chosen.sum.x, .above = chosen.sum.above, .below = chosen.sum.below, .block_start = out.height };
        var x: u32 = 0;
        for (parts, 0..) |s, k| {
            const r = local(s, start, chosen.end) orelse continue;
            const m = shape.at(shape.ctx, s.run, s.run.bytes[r.lo..r.hi]) orelse return hold;
            if (out.fragment_count == out.fragments.len or m.above > line.above or m.below > line.below) return hold;
            out.fragments[out.fragment_count] = .{
                .ordinal = @intCast(k),
                .source = s.run.source,
                .kind = s.run.kind,
                .start = @intCast(r.lo),
                .end = @intCast(r.hi),
                .x = x,
                .y = out.height + line.above - m.above,
                .width = m.width,
            };
            out.fragment_count += 1;
            x = try std.math.add(u32, x, m.width);
        }
        if (x != line.width) return hold;
        out.lines[out.line_count] = line;
        out.line_count += 1;
        out.height = try std.math.add(u32, out.height, line.above + line.below);
        start = chosen.end + @intFromBool(chosen.end != n);
    }
    return out;
}

fn fake(_: *const anyopaque, s: Span, bytes: []const u8) ?Metrics {
    return .{ .width = @intCast(bytes.len * if (s.kind == .body) @as(usize, 2) else 3), .above = 6, .below = 4 };
}
test "generated markers keep identities across a wrapped inline CODE" {
    var opaque_ctx: u8 = 0;
    const cb: Shape = .{ .ctx = &opaque_ctx, .at = fake };
    const s = [_]Span{ .{ .source = 2, .kind = .body, .bytes = "Set " }, .{ .source = 3, .kind = .code_before, .bytes = "[" }, .{ .source = 3, .kind = .code, .bytes = "npm run dev" }, .{ .source = 3, .kind = .code_after, .bytes = "]" }, .{ .source = 5, .kind = .body, .bytes = " now." } };
    const result = try format(&s, 33, .{ .width = 0, .above = 6, .below = 4 }, cb);
    try std.testing.expectEqual(@as(usize, 2), result.line_count);
    var before: usize = 0;
    var after: usize = 0;
    for (result.fragments[0..result.fragment_count]) |p| {
        if (p.kind == .code_before) {
            try std.testing.expectEqual(@as(u16, 3), p.source);
            before += 1;
        }
        if (p.kind == .code_after) {
            try std.testing.expectEqual(@as(u16, 3), p.source);
            after += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 1), before);
    try std.testing.expectEqual(@as(usize, 1), after);
    try std.testing.expectError(hold, format(s[0..3], 26, .{ .width = 0, .above = 6, .below = 4 }, cb));
}
