//! Bounded simple orthogonal CSS border-box clip geometry. No selectors,
//! visibility overrides, intersection repair or external resources.
const std = @import("std");
pub const Error = error{ UnsupportedClipPath, ClipGeometryLimit };
const limit = 12;
const basis = 10_000;
pub const RelativePoint = struct { x: u16, y: u16 };
pub const Point = struct { x_640000: i64, y_640000: i64 };
pub const Box64 = struct { x: i32, y: i32, width: u32, height: u32 };
pub const Geometry = struct { points: [limit]Point = undefined, count: u8 };
pub const Shape = struct {
    points: [limit]RelativePoint = @splat(.{ .x = 0, .y = 0 }),
    count: u8 = 0,

    pub fn parse(raw: []const u8) Error!Shape {
        const ws = " \t\r\n\x0c";
        const value = std.mem.trim(u8, raw, ws);
        if (value.len < 10 or value.len > 384 or !std.ascii.startsWithIgnoreCase(value, "polygon(") or
            value[value.len - 1] != ')') return error.UnsupportedClipPath;
        var terms = std.mem.splitScalar(u8, value[8 .. value.len - 1], ',');
        var output: Shape = .{};
        while (terms.next()) |term| {
            if (output.count == limit) return error.ClipGeometryLimit;
            var values = std.mem.tokenizeAny(u8, term, ws);
            const x = try coordinate(values.next() orelse return error.UnsupportedClipPath);
            const y = try coordinate(values.next() orelse return error.UnsupportedClipPath);
            if (values.next() != null) return error.UnsupportedClipPath;
            output.points[output.count] = .{ .x = x, .y = y };
            output.count += 1;
        }
        if (output.count < 4 or output.count % 2 != 0) return error.UnsupportedClipPath;
        for (0..output.count) |i| {
            const points = output.points[0..output.count];
            const a = points[i];
            const b = points[(i + 1) % points.len];
            const c = points[(i + 2) % points.len];
            if ((a.x == b.x) == (a.y == b.y)) return error.UnsupportedClipPath;
            if ((a.x == b.x and b.x == c.x) or (a.y == b.y and b.y == c.y)) return error.UnsupportedClipPath;
            for (@min(i + 2, points.len)..points.len) |j| {
                if (i == 0 and j + 1 == points.len) continue;
                if (intersect(a, b, points[j], points[(j + 1) % points.len])) return error.UnsupportedClipPath;
            }
        }
        return output;
    }

    /// Fixed rational border-box coordinates: 1/640000 of a CSS pixel.
    pub fn resolve(self: Shape, rect: Box64) Error!Geometry {
        if (self.count < 4 or self.count > limit or rect.width == 0 or rect.height == 0 or
            rect.width > 1 << 22 or rect.height > 1 << 22) return error.ClipGeometryLimit;
        var result: Geometry = .{ .count = self.count };
        for (self.points[0..self.count], 0..) |p, i| {
            if (p.x > basis or p.y > basis) return error.UnsupportedClipPath;
            result.points[i] = .{ .x_640000 = @as(i64, rect.x) * basis + @as(i64, rect.width) * p.x,
                .y_640000 = @as(i64, rect.y) * basis + @as(i64, rect.height) * p.y };
        }
        return result;
    }
};

fn coordinate(raw: []const u8) Error!u16 {
    if (std.mem.eql(u8, raw, "0") or std.ascii.eqlIgnoreCase(raw, "0px")) return 0;
    if (raw.len < 2 or raw[raw.len - 1] != '%') return error.UnsupportedClipPath;
    const n = raw[0 .. raw.len - 1];
    const decimal = std.mem.indexOfScalar(u8, n, '.') orelse n.len;
    const whole = n[0..decimal];
    if (whole.len > 3 or (whole.len == 0 and decimal == n.len)) return error.UnsupportedClipPath;
    const frac = if (decimal < n.len) n[decimal + 1 ..] else "";
    if ((decimal < n.len and frac.len == 0) or frac.len > 2) return error.UnsupportedClipPath;
    var left: u16 = 0;
    for (whole) |digit| {
        if (!std.ascii.isDigit(digit)) return error.UnsupportedClipPath;
        left = left * 10 + digit - '0';
    }
    if (left > 100) return error.UnsupportedClipPath;
    var right: u16 = 0;
    for (frac) |digit| {
        if (!std.ascii.isDigit(digit)) return error.UnsupportedClipPath;
        right = right * 10 + digit - '0';
    }
    const total = left * 100 + (if (frac.len == 1) right * 10 else right);
    return if (total <= basis) total else error.UnsupportedClipPath;
}

fn intersect(a: RelativePoint, b: RelativePoint, c: RelativePoint, d: RelativePoint) bool {
    return @max(@min(a.x, b.x), @min(c.x, d.x)) <= @min(@max(a.x, b.x), @max(c.x, d.x)) and
        @max(@min(a.y, b.y), @min(c.y, d.y)) <= @min(@max(a.y, b.y), @max(c.y, d.y));
}

test "relative shape retains measured fractional cuts; diagonal and invalid source hold" {
    const shape = try Shape.parse("polygon(0 60%,25% 60%,25% 100%,60% 100%,60% 50%,80% 50%,80% 0,0 0)");
    const g = try shape.resolve(.{ .x = 0, .y = 34_681, .width = 1280 * 64, .height = 91 * 64 });
    try std.testing.expectEqual(@as(u8, 8), g.count);
    try std.testing.expectEqual(@as(i64, 64 * 320 * basis), g.points[2].x_640000);
    try std.testing.expectEqual(@as(i64, (34_681 + 91 * 64) * basis), g.points[2].y_640000);
    try std.testing.expectEqual(@as(i64, 34_681 * basis + 91 * 64 * 6000), g.points[0].y_640000);
    for ([_][]const u8{
        "polygon(0 0,100% 0,100% 100%,20% 50%)",
        "polygon(0 0,100% 0,100% 100%,50% 100%,50% 0,0 0)",
        "polygon(evenodd,0 0,100% 0,100% 100%,0 100%)",
        "polygon(0 0,100% 0,100% 100%,0 100%) content-box",
    }) |raw| try std.testing.expectError(error.UnsupportedClipPath, Shape.parse(raw));
}
