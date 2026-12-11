//! Bounded convex CSS polygon in the element's untransformed border box.
const std = @import("std");
const orth = @import("orthogonal_clip.zig");
const Error = orth.Error;
const ws = " \t\r\n\x0c";
const scale = 10_000;
const limit = 8;
const Length = struct { pct: u16 = 0, px100: i32 = 0 };
const Vertex = struct { x: Length = .{}, y: Length = .{} };
pub const Shape = struct {
    vertices: [limit]Vertex = @splat(.{}),
    count: u8 = 0,

    pub fn parse(value: []const u8) Error!Shape {
        if (value.len < 10 or value.len > 384 or !std.ascii.startsWithIgnoreCase(value, "polygon(") or value[value.len - 1] != ')')
            return error.UnsupportedClipPath;
        var terms = std.mem.splitScalar(u8, value[8 .. value.len - 1], ',');
        var out: Shape = .{};
        while (terms.next()) |term| {
            if (out.count == limit) return error.ClipGeometryLimit;
            var rem = term;
            const x = try coordinate(&rem);
            if (rem.len == 0 or std.mem.indexOfScalar(u8, ws, rem[0]) == null) return error.UnsupportedClipPath;
            const y = try coordinate(&rem);
            if (std.mem.trim(u8, rem, ws).len != 0) return error.UnsupportedClipPath;
            out.vertices[out.count] = .{ .x = x, .y = y };
            out.count += 1;
        }
        if (out.count < 3) return error.UnsupportedClipPath;
        return out;
    }

    pub fn resolve(self: Shape, bounds: orth.Box64) Error!orth.Geometry {
        if (self.count < 3 or self.count > limit or bounds.width == 0 or bounds.height == 0 or
            bounds.width > 1 << 22 or bounds.height > 1 << 22) return error.ClipGeometryLimit;
        var result: orth.Geometry = .{ .count = self.count };
        for (self.vertices[0..self.count], 0..) |p, i| {
            const x = used(p.x, bounds.width);
            const y = used(p.y, bounds.height);
            if (x < 0 or x > @as(i64, bounds.width) * scale or y < 0 or y > @as(i64, bounds.height) * scale)
                return error.UnsupportedClipPath;
            result.points[i] = .{ .x_640000 = @as(i64, bounds.x) * scale + x, .y_640000 = @as(i64, bounds.y) * scale + y };
        }
        const pts = result.points[0..result.count];
        var winding: ?bool = null;
        // Every remaining vertex must be on the same open half-plane
        // for every edge. Reject duplicate, collinear and star orderings.
        for (pts, 0..) |a, i| {
            const following = (i + 1) % pts.len;
            const b = pts[following];
            for (pts, 0..) |c, j| {
                if (j == i or j == following) continue;
                const cross = @as(i128, b.x_640000 - a.x_640000) * (c.y_640000 - a.y_640000) -
                    @as(i128, b.y_640000 - a.y_640000) * (c.x_640000 - a.x_640000);
                if (cross == 0 or (winding != null and winding.? != (cross > 0))) return error.UnsupportedClipPath;
                winding = cross > 0;
            }
        }
        return result;
    }
};
fn used(v: Length, extent64: u32) i64 {
    return @as(i64, extent64) * v.pct + @as(i64, v.px100) * 6400;
}
fn coordinate(rem: *[]const u8) Error!Length {
    const text = std.mem.trimStart(u8, rem.*, ws);
    if (std.ascii.startsWithIgnoreCase(text, "calc(")) {
        const end = std.mem.indexOfScalar(u8, text, ')') orelse return error.UnsupportedClipPath;
        var args = std.mem.tokenizeAny(u8, text[5..end], ws);
        const pct = try percentage(args.next() orelse return error.UnsupportedClipPath);
        const op = args.next() orelse return error.UnsupportedClipPath;
        const px = try pixels(args.next() orelse return error.UnsupportedClipPath);
        if (args.next() != null or op.len != 1 or (op[0] != '+' and op[0] != '-')) return error.UnsupportedClipPath;
        rem.* = text[end + 1 ..];
        return .{ .pct = pct, .px100 = if (op[0] == '-') -px else px };
    }
    const end = std.mem.indexOfAny(u8, text, ws) orelse text.len;
    rem.* = text[end..];
    const token = text[0..end];
    if (std.mem.eql(u8, token, "0")) return .{};
    if (std.mem.endsWith(u8, token, "%")) return .{ .pct = try percentage(token) };
    return .{ .px100 = try pixels(token) };
}
fn percentage(raw: []const u8) Error!u16 {
    if (!std.mem.endsWith(u8, raw, "%")) return error.UnsupportedClipPath;
    const cents = try decimal100(raw[0 .. raw.len - 1]);
    if (cents > scale) return error.UnsupportedClipPath;
    return @intCast(cents);
}
fn pixels(raw: []const u8) Error!i32 {
    if (!std.ascii.endsWithIgnoreCase(raw, "px")) return error.UnsupportedClipPath;
    return try decimal100(raw[0 .. raw.len - 2]);
}
fn decimal100(raw: []const u8) Error!i32 {
    const dot = std.mem.indexOfScalar(u8, raw, '.') orelse raw.len;
    if (dot > 4 or raw.len == 0 or (dot != raw.len and (raw.len < dot + 2 or raw.len > dot + 3))) return error.UnsupportedClipPath;
    var value: i32 = 0;
    for (raw, 0..) |c, i| {
        if (i == dot) continue;
        if (!std.ascii.isDigit(c)) return error.UnsupportedClipPath;
        value = value * 10 + c - '0';
    }
    return if (dot == raw.len) value * 100 else if (raw.len == dot + 2) value * 10 else value;
}
test "percentage and absolute bevel sources keep fractional border box coordinates" {
    const shape = try Shape.parse("polygon(0 0,100% 0,100% calc(100% - 112.00px),calc(100% - 112px) 100%,0 100%)");
    const rect: orth.Box64 = .{ .x = 25 * 64, .y = 234602, .width = 605 * 64, .height = 580 * 64 };
    const g = try shape.resolve(rect);
    try std.testing.expectEqual(@as(i64, 518 * 640000), g.points[3].x_640000);
    try std.testing.expectEqual(@as(i64, (234602 + 468 * 64) * 10000), g.points[2].y_640000);
    try std.testing.expectError(error.UnsupportedClipPath, shape.resolve(.{ .x = 0, .y = 0, .width = 20 * 64, .height = 20 * 64 }));
    const star = try Shape.parse("polygon(0 0,100% 100%,100% 0,0 100%)");
    try std.testing.expectError(error.UnsupportedClipPath, star.resolve(rect));
    try std.testing.expectError(error.UnsupportedClipPath, Shape.parse("polygon(0 0,100% 100%,0 calc(100%-4px))"));
}
