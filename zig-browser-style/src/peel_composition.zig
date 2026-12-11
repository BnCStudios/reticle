//! Typed geometry handoff for a beveled sibling and signed-axis peel under an
//! independently filtered owner. This is not a raster or cascade admission.
const std = @import("std");
const polygon = @import("group_polygon.zig");
const orth = @import("orthogonal_clip.zig");
const axis = @import("axis_exchange.zig");
const Error = error{InvalidPeelComposition} || orth.Error || error{UnsupportedAxisExchange};
const fine_per_px64 = 10000;

pub const Rect64 = struct {
    x: i64,
    y: i64,
    width: u32,
    height: u32,

    fn border(r: Rect64) Error!orth.Box64 {
        if (r.width == 0 or r.height == 0 or r.width > 1 << 22 or r.height > 1 << 22)
            return error.InvalidPeelComposition;
        return .{
            .x = std.math.cast(i32, r.x) orelse return error.InvalidPeelComposition,
            .y = std.math.cast(i32, r.y) orelse return error.InvalidPeelComposition,
            .width = r.width,
            .height = r.height,
        };
    }
};

pub const DropShadow = struct {
    x_64: i32,
    y_64: i32,
    blur_64: u32,
    rgb: [3]f64,
    alpha: f64,

    /// One explicit color and three exact px64 lengths, in author or
    /// computed CSS order. A filter list, unresolved colors, and mixed
    /// unit bases remain held rather than losing a stage.
    pub fn parse(raw: []const u8) Error!DropShadow {
        const input = std.mem.trim(u8, raw, " \t\r\n\x0c");
        const prefix = "drop-shadow(";
        if (input.len <= prefix.len or input.len > 256 or !std.ascii.startsWithIgnoreCase(input, prefix) or input[input.len - 1] != ')')
            return error.InvalidPeelComposition;
        var tokens: @import("visual_values.zig").Tokens = .{ .raw = input[prefix.len .. input.len - 1] };
        var lengths: [3]i32 = undefined;
        var len: u8 = 0;
        var rgba: ?[4]f64 = null;
        while (tokens.next() catch return error.InvalidPeelComposition) |token| {
            if (exactPx64(token)) |value| {
                if (len == lengths.len) return error.InvalidPeelComposition;
                lengths[len] = value;
                len += 1;
            } else {
                if (rgba != null or (len != 0 and len != lengths.len)) return error.InvalidPeelComposition;
                rgba = @import("color_cssom.zig").paintSdrUnquantized(token, .{}) orelse return error.InvalidPeelComposition;
            }
        }
        if (len != lengths.len or lengths[2] < 0) return error.InvalidPeelComposition;
        const color = rgba orelse return error.InvalidPeelComposition;
        const out: DropShadow = .{ .x_64 = lengths[0], .y_64 = lengths[1], .blur_64 = @intCast(lengths[2]), .rgb = color[0..3].*, .alpha = color[3] };
        try out.validate();
        return out;
    }

    fn validate(s: DropShadow) Error!void {
        if (@abs(s.x_64) > 256 * 64 or @abs(s.y_64) > 256 * 64 or s.blur_64 > 128 * 64 or !std.math.isFinite(s.alpha) or s.alpha <= 0 or s.alpha > 1)
            return error.InvalidPeelComposition;
        for (s.rgb) |channel| if (!std.math.isFinite(channel) or channel < 0 or channel > 1) return error.InvalidPeelComposition;
    }
};

fn exactPx64(token: []const u8) ?i32 {
    if (std.mem.eql(u8, token, "0")) return 0;
    if (token.len < 3 or !std.ascii.endsWithIgnoreCase(token, "px")) return null;
    const length = @import("font_length.zig").number(token[0 .. token.len - 2]) orelse return null;
    const n = length * 64;
    if (!std.math.isFinite(n) or @abs(n) > 256 * 64 or @trunc(n) != n) return null;
    return @intFromFloat(n);
}

/// Intentionally do not intersect these rectangles or reuse one for both.
/// Source clip belongs to the filter owner. Final output may instead be
/// clipped by a distinct ancestor; rounding and AA are still up to the
/// eventual compositor. Bevel sibling is never part of peel filter input.
pub const Plan = struct {
    bevel: orth.Geometry,
    peel_local: orth.Geometry,
    peel_page: orth.Geometry,
    peel_axes: axis.Plan,
    filter_source_clip: Rect64,
    filter: DropShadow,
    ancestor_output_clip: ?Rect64,
};

pub fn bind(
    bevel: polygon.Shape,
    bevel_border: Rect64,
    peel: polygon.Shape,
    peel_border: Rect64,
    transform: axis.Transform,
    pivot: ?@import("transform_origin.zig").Value,
    owner_overflow: Rect64,
    shadow: DropShadow,
    ancestor_output_clip: ?Rect64,
) Error!Plan {
    const bezel = try bevel_border.border();
    const source = try peel_border.border();
    _ = try owner_overflow.border();
    if (ancestor_output_clip) |clip| _ = try clip.border();
    try shadow.validate();
    const local = try peel.resolve(.{ .x = 0, .y = 0, .width = source.width, .height = source.height });
    const mapping = try transform.bind(pivot, .{ .x = source.x, .y = source.y }, source.width, source.height);
    return .{
        .bevel = try bevel.resolve(bezel),
        .peel_local = local,
        .peel_page = try projectFine(local, mapping),
        .peel_axes = mapping,
        .filter_source_clip = owner_overflow,
        .filter = shadow,
        .ancestor_output_clip = ancestor_output_clip,
    };
}

pub fn projectFine(local: orth.Geometry, plan: axis.Plan) Error!orth.Geometry {
    if (local.count < 3 or local.count > local.points.len) return error.InvalidPeelComposition;
    var projected: orth.Geometry = .{ .count = local.count };
    for (local.points[0..local.count], projected.points[0..local.count]) |pt, *out| {
        const x = @as(i128, plan.base.x) * fine_per_px64 + @as(i128, @backingInt(plan.axis.x_from_y)) * pt.y_640000;
        const y = @as(i128, plan.base.y) * fine_per_px64 + @as(i128, @backingInt(plan.axis.y_from_x)) * pt.x_640000;
        out.* = .{
            .x_640000 = std.math.cast(i64, x) orelse return error.InvalidPeelComposition,
            .y_640000 = std.math.cast(i64, y) orelse return error.InvalidPeelComposition,
        };
    }
    return projected;
}

pub fn inverseFine(page: orth.Point, plan: axis.Plan) Error!orth.Point {
    const x = (@as(i128, page.y_640000) - @as(i128, plan.base.y) * fine_per_px64) * @as(i128, @backingInt(plan.axis.y_from_x));
    const y = (@as(i128, page.x_640000) - @as(i128, plan.base.x) * fine_per_px64) * @as(i128, @backingInt(plan.axis.x_from_y));
    return .{
        .x_640000 = std.math.cast(i64, x) orelse return error.InvalidPeelComposition,
        .y_640000 = std.math.cast(i64, y) orelse return error.InvalidPeelComposition,
    };
}

test "project and invert fine polygon without rounding fractional vertex into CSS pixels" {
    const shape = try polygon.Shape.parse("polygon(0 0,100% 0,100% 25.11%,0 100%)");
    const bounds: Rect64 = .{ .x = 72, .y = -235, .width = 173 * 64, .height = 93 * 64 };
    const plan = try bind(shape, bounds, shape, bounds, try axis.Transform.parse("translate(2px,4px) matrix(0,1,-1,0,0,0)"), try @import("transform_origin.zig").Value.parse("center center"), bounds, .{ .x_64 = 4 * 64, .y_64 = 6 * 64, .blur_64 = 10 * 64, .rgb = .{ 0, 0, 0 }, .alpha = 0.16 }, null);
    try std.testing.expect(@mod(plan.peel_local.points[2].y_640000, fine_per_px64) != 0);
    for (plan.peel_local.points[0..plan.peel_local.count], plan.peel_page.points[0..plan.peel_page.count]) |before, after|
        try std.testing.expectEqual(before, try inverseFine(after, plan.peel_axes));
}

test "exact single shadow makes filter chains and unresolved clip-space lengths fail closed" {
    const declared = try DropShadow.parse("drop-shadow(4px 6px 10px rgba(0, 0, 0, 0.16))");
    const computed = try DropShadow.parse("drop-shadow(rgba(0, 0, 0, 0.16) 4px 6px 10px)");
    try std.testing.expectEqual(declared, computed);
    try std.testing.expectEqual(@as(f64, 0.16), computed.alpha);
    for ([_][]const u8{
        "drop-shadow(4px 6px 10px black) blur(3px)",
        "drop-shadow(4px 6px 10px currentColor)",
        "drop-shadow(4px 6px -10px black)",
        "drop-shadow(4% 6px 10px black)",
        "drop-shadow(4px black 6px 10px)",
    }) |candidate| try std.testing.expectError(error.InvalidPeelComposition, DropShadow.parse(candidate));
}
