//! Preserve real text/anchor/emphasis rosters while measuring line breaks.
//! Compatible adjacent text runs can share shaping; unlike faces never do.
const std = @import("std");
const prose = @import("bounded_long_prose.zig");
const hold = error.UnprovedTerminalMixedProse;
pub const Kind = enum { outer_text, link, emphasis };
pub const Face = enum { body, italic };
pub const Piece = struct {
    source: u16,
    parent: u16,
    text: []const u8,
    kind: Kind,
    href: ?[]const u8 = null,
    own_inline_box_metrics: bool = false,
};
pub fn Mix(comptime Shape: type) type {
    return struct {
        shape: Shape,
        const Self = @This();
        const Segment = struct { begin: usize, end: usize, face: Face, separate: bool };
        const Plan = struct {
            spans: [16]Segment,
            span_count: usize,
            bytes: [1024]u8,
            bytes_used: usize,
        };
        const Candidate = struct {
            shaper: Shape,
            content: *const Plan,
            pub fn advance64(self: Candidate, bytes: []const u8) !u32 {
                const base = @intFromPtr(self.content.bytes[0..self.content.bytes_used].ptr);
                const ptr = @intFromPtr(bytes.ptr);
                if (ptr < base or ptr - base > self.content.bytes_used) return hold;
                const a = ptr - base;
                if (bytes.len == 0 or bytes.len > self.content.bytes_used - a) return hold;
                const b = a + bytes.len;
                var total: u32 = 0;
                var matched: usize = 0;
                for (self.content.spans[0..self.content.span_count]) |s| {
                    const start = @max(a, s.begin);
                    const end = @min(b, s.end);
                    if (start >= end) continue;
                    // Wrapping through an exact eligible emphasis matters
                    // when its layout has inter-word spaces. Small single
                    // emphasis keeps full real run or the measured slice.
                    const w = try self.shaper.width64(s.face, self.content.bytes[start..end]);
                    matched += end - start;
                    total = std.math.add(u32, total, w) catch return hold;
                }
                if (matched != bytes.len) return hold;
                return total;
            }
        };

        pub fn measure(self: Self, owner: u16, pieces: []const Piece, inline64: u32, strut64: u32) !prose.Used {
            if (owner == 0 or pieces.len == 0 or pieces.len > 16) return hold;
            var previous = owner;
            var plan: Plan = .{ .spans = undefined, .span_count = 0, .bytes = undefined, .bytes_used = 0 };
            for (pieces) |p| {
                if (p.parent != owner or p.source <= previous or p.text.len == 0 or
                    p.text.len > plan.bytes.len - plan.bytes_used or (p.kind == .link) != (p.href != null))
                    return hold;
                if (p.href) |href| if (href.len < 2 or href.len > 512 or
                    (!std.mem.startsWith(u8, href, "/") and !std.mem.startsWith(u8, href, "https://")) or
                    std.mem.indexOfAny(u8, href, "\x00\r\n\t ") != null)
                    return hold;
                const f: Face = if (p.kind == .emphasis) .italic else .body;
                const end = plan.bytes_used + p.text.len;
                @memcpy(plan.bytes[plan.bytes_used..end], p.text);
                if (plan.span_count != 0 and plan.spans[plan.span_count - 1].face == f and
                    !plan.spans[plan.span_count - 1].separate and !p.own_inline_box_metrics)
                {
                    plan.spans[plan.span_count - 1].end = end;
                } else {
                    plan.spans[plan.span_count] = .{ .begin = plan.bytes_used, .end = end, .face = f, .separate = p.own_inline_box_metrics };
                    plan.span_count += 1;
                }
                plan.bytes_used = end;
                previous = p.source;
            }
            return prose.place(Candidate{ .shaper = self.shape, .content = &plan }, plan.bytes[0..plan.bytes_used], inline64, strut64);
        }
    };
}
const Witness = struct {
    fn width64(_: Witness, face: Face, s: []const u8) !u32 {
        if (face == .italic and !std.mem.eql(u8, s, "are")) return hold;
        if (std.mem.eql(u8, s, "The others ")) return 640;
        return @as(u32, @intCast(s.len)) * (if (face == .body) @as(u32, 64) else 32);
    }
};
test "anchor preserves source and compatible shaping; real emphasis uses distinct face" {
    const shaper: Mix(Witness) = .{ .shape = .{} };
    const pieces = [_]Piece{
        .{ .source = 3, .parent = 2, .kind = .outer_text, .text = "The " },
        .{ .source = 4, .parent = 2, .kind = .link, .text = "others", .href = "/a" },
        .{ .source = 6, .parent = 2, .kind = .outer_text, .text = " " },
        .{ .source = 7, .parent = 2, .kind = .emphasis, .text = "are" },
    };
    const result = try shaper.measure(2, &pieces, 1000, 512);
    try std.testing.expectEqual(@as(u32, 736), result.lines[0].width64);
    var stale = pieces;
    stale[3].parent = 1;
    try std.testing.expectError(hold, shaper.measure(2, &stale, 1000, 512));
}
