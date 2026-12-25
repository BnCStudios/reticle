//! Computed positions, sizes and repeats of one background layer. Null when a value is none.

const std = @import("std");
const length_value = @import("length_value.zig");
const serialize = @import("serialize.zig");
const source_text = @import("source_text.zig");

const Allocator = std.mem.Allocator;
const Error = Allocator.Error;
const LengthContext = length_value.LengthContext;
const eql = std.ascii.eqlIgnoreCase;
const matchesAny = source_text.matchesAnyIgnoreCase;

/// A share of the free space and pixels.
const Offset = struct {
    percent: ?f32 = null,
    px: f32 = 0,

    fn parse(token: []const u8, ctx: LengthContext) ?Offset {
        const len = length_value.parseLength(token) orelse return null;
        if (!len.dependsOnPercentage()) return .{ .px = len.toPx(ctx) };
        if (len.has_math_expr) return null;
        if (!len.is_calc) return .{ .percent = len.value };
        var fixed = len;
        fixed.calc_terms.percent = 0;
        return .{ .percent = len.calc_terms.percent, .px = fixed.toPx(ctx) };
    }

    fn fromEnd(self: Offset) Offset {
        return .{ .percent = 100 - (self.percent orelse 0), .px = 0 - self.px };
    }

    fn text(self: Offset, a: Allocator) Error![]const u8 {
        const percent = self.percent orelse return serialize.pxText(a, self.px);
        const share = try serialize.numberWith(a, percent, "%");
        if (self.px == 0) return share;
        return std.fmt.allocPrint(a, "calc({s} {c} {s})", .{ share, @as(u8, if (self.px < 0) '-' else '+'), try serialize.pxText(a, @abs(self.px)) });
    }
};

const Edge = enum { left, right, top, bottom, center };

fn edgeOf(token: []const u8) ?Edge {
    inline for (comptime std.enums.values(Edge)) |edge| if (eql(token, @tagName(edge))) return edge;
    return null;
}

pub fn position(a: Allocator, toks: []const []const u8, ctx: LengthContext) Error!?[]const u8 {
    if (toks.len == 0 or toks.len > 4) return null;
    var axes = [2]?Offset{ null, null };
    var centers: usize = 0;
    var i: usize = 0;
    while (i < toks.len) : (i += 1) {
        const edge = edgeOf(toks[i]) orelse {
            // A bare offset is for the axis of its place, and only one or two values can have it.
            if (toks.len > 2 or axes[i] != null) return null;
            axes[i] = Offset.parse(toks[i], ctx) orelse return null;
            continue;
        };
        if (edge == .center) {
            centers += 1;
            continue;
        }
        const axis: usize = if (edge == .left or edge == .right) 0 else 1;
        if (axes[axis] != null) return null;
        // `left 5px` alone is a side and a vertical offset.
        const offset: Offset = if (toks.len > 2 and i + 1 < toks.len and edgeOf(toks[i + 1]) == null) blk: {
            i += 1;
            break :blk Offset.parse(toks[i], ctx) orelse return null;
        } else .{ .percent = 0 };
        axes[axis] = if (edge == .right or edge == .bottom) offset.fromEnd() else offset;
    }
    for (&axes) |*axis| {
        if (axis.* == null) axis.* = .{ .percent = 50 } else continue;
        centers -|= 1;
    }
    if (centers > 0) return null;
    return try std.mem.join(a, " ", &.{ try axes[0].?.text(a), try axes[1].?.text(a) });
}

pub fn size(a: Allocator, toks: []const []const u8, ctx: LengthContext) Error!?[]const u8 {
    if (toks.len == 1 and matchesAny(toks[0], &.{ "cover", "contain" })) return try std.ascii.allocLowerString(a, toks[0]);
    if (toks.len == 0 or toks.len > 2) return null;
    var texts = [2][]const u8{ "auto", "auto" };
    for (toks, texts[0..toks.len]) |t, *text| {
        if (!eql(t, "auto")) text.* = try (Offset.parse(t, ctx) orelse return null).text(a);
    }
    if (eql(texts[0], "auto") and eql(texts[1], "auto")) return "auto";
    return try std.mem.join(a, " ", &texts);
}

pub fn repeat(a: Allocator, toks: []const []const u8, _: LengthContext) Error!?[]const u8 {
    const text = try std.ascii.allocLowerString(a, try std.mem.join(a, " ", toks));
    if (std.mem.eql(u8, text, "repeat no-repeat")) return "repeat-x";
    if (std.mem.eql(u8, text, "no-repeat repeat")) return "repeat-y";
    return if (toks.len == 2 and eql(toks[0], toks[1])) text[0..toks[0].len] else text;
}

pub fn keyword(a: Allocator, toks: []const []const u8, _: LengthContext) Error!?[]const u8 {
    return if (toks.len == 1) try std.ascii.allocLowerString(a, toks[0]) else null;
}
