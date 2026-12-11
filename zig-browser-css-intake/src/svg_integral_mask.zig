//! Detached bounded authored integral SVG mask compositor. Receives typed
//! resource ownership and resolved user-space geometry, never DOM markup.
//! It does not grant CSS admission or approximate rings, filters or AA.
const std = @import("std");
pub const Error = error{UnsupportedIntegralSvgMask};
pub const Mode = enum { luminance, alpha };
pub const side: usize = 24;
pub const Color = [3]u8;
pub const Origin = struct { x: u16, y: u16 };
pub const Box = struct {
    x: i16,
    y: i16,
    width: u16,
    height: u16,

    fn right(b: Box) i32 {
        return @as(i32, b.x) + b.width;
    }
    fn bottom(b: Box) i32 {
        return @as(i32, b.y) + b.height;
    }
    fn supported(b: Box) bool {
        return b.x >= -32 and b.y >= -32 and b.width != 0 and b.height != 0 and
            right(b) <= 56 and bottom(b) <= 56;
    }
    fn contains(b: Box, x: i32, y: i32) bool {
        return x >= b.x and y >= b.y and x < right(b) and y < bottom(b);
    }
};
/// A unit-scale SVG viewBox maps user-space coordinates to tile-local
/// coordinates by translation alone. Device placement is independent.
pub const UnitView = struct {
    x: i16,
    y: i16,

    pub fn fromViewBox(x: f64, y: f64, width: f64, height: f64) ?UnitView {
        if (width != side or height != side or !std.math.isFinite(x) or !std.math.isFinite(y) or
            @trunc(x) != x or @trunc(y) != y or @abs(x) > 32 or @abs(y) > 32) return null;
        return .{ .x = @intFromFloat(x), .y = @intFromFloat(y) };
    }

    /// Keep both the authored and translated boxes inside the compositor's
    /// existing bounds. Never move the host, clip early or change paint order.
    pub fn local(view: UnitView, source: Box) Error!Box {
        if (!source.supported() or view.x < -32 or view.x > 32 or view.y < -32 or view.y > 32)
            return error.UnsupportedIntegralSvgMask;
        var box = source;
        box.x -= view.x;
        box.y -= view.y;
        if (!box.supported()) return error.UnsupportedIntegralSvgMask;
        return box;
    }
};

test "unit SVG view translates resource and consumer without changing their extent" {
    const b: Box = .{ .x = -2, .y = 6, .width = 11, .height = 12 };
    const view = UnitView.fromViewBox(-3, 7, side, side).?;
    try std.testing.expectEqualDeep(Box{ .x = 1, .y = -1, .width = 11, .height = 12 }, try view.local(b));
    try std.testing.expect(UnitView.fromViewBox(-0.5, 0, side, side) == null);
    try std.testing.expect(UnitView.fromViewBox(0, 0, side, side + 1) == null);
    try std.testing.expect(UnitView.fromViewBox(0, 33, side, side) == null);
    try std.testing.expectError(error.UnsupportedIntegralSvgMask, view.local(.{ .x = -33, .y = 0, .width = 1, .height = 1 }));
    try std.testing.expectError(error.UnsupportedIntegralSvgMask, view.local(.{ .x = 53, .y = 0, .width = 1, .height = 1 }));
}

pub const Shape = struct {
    box: Box,
    // A straight sRGB gray source. Only opaque channels or proven half-alpha black/white.
    gray: u8,
    alpha: u8 = 255,
};
pub const OwnedScope = struct {
    matched_unique_local_resource: bool,
    integral_unit_host_identity: bool,
    user_space_units_on_mask_and_contents: bool,
    rectangular_hidden_overflow: bool,
    plain_srgb_opaque_white_consumer_over_opaque_canvas: bool,
};
pub const Input = struct {
    scope: OwnedScope,
    mode: Mode,
    host_origin: Origin,
    viewport_width: u16,
    viewport_height: u16,
    canvas: Color,
    mask_region: Box,
    target: Box,
    // DOM painter order onto transparent resource surface, then mode conversion.
    shapes_in_paint_order: []const Shape,
};
pub const Tile = struct {
    origin: Origin,
    pixels: [side * side]Color,
};

fn scale(channel: u8, alpha: u8) u8 {
    return @intCast((@as(u32, channel) * alpha + 127) / 255);
}

pub fn render(v: Input) Error!Tile {
    if (!v.scope.matched_unique_local_resource or !v.scope.integral_unit_host_identity or
        !v.scope.user_space_units_on_mask_and_contents or !v.scope.rectangular_hidden_overflow or
        !v.scope.plain_srgb_opaque_white_consumer_over_opaque_canvas or
        v.viewport_width > 4096 or v.viewport_height > 4096 or
        @as(u32, v.host_origin.x) + side > v.viewport_width or @as(u32, v.host_origin.y) + side > v.viewport_height or
        !v.mask_region.supported() or !v.target.supported() or
        v.shapes_in_paint_order.len == 0 or v.shapes_in_paint_order.len > 8)
        return error.UnsupportedIntegralSvgMask;
    for (v.shapes_in_paint_order) |q| {
        if (!q.box.supported() or
            (q.alpha != 255 and (q.alpha != 128 or (q.gray != 0 and q.gray != 255))))
            return error.UnsupportedIntegralSvgMask;
    }

    var out: Tile = .{ .origin = v.host_origin, .pixels = undefined };
    // Source shape, explicit mask region, consumer coverage and the outer
    // SVG host are independent. Intersections commute only for this
    // binary, integer geometric subset and with no neighborhood effects.
    for (0..side) |j| for (0..side) |i| {
        const x: i32 = @intCast(i);
        const y: i32 = @intCast(j);
        var amount: u8 = 0;
        if (v.mask_region.contains(x, y) and v.target.contains(x, y)) {
            var gray: u8 = 0;
            var alpha: u8 = 0;
            for (v.shapes_in_paint_order) |q| {
                if (!q.box.contains(x, y)) continue;
                const inv = 255 - q.alpha;
                gray = scale(q.gray, q.alpha) + scale(gray, inv);
                alpha = q.alpha + scale(alpha, inv);
            }
            amount = if (v.mode == .alpha) alpha else gray;
        }
        var color: Color = undefined;
        for (v.canvas, 0..) |b, k| color[k] = amount + @as(u8, @intCast((@as(u32, b) * (256 - @as(u32, amount))) >> 8));
        out.pixels[j * side + i] = color;
    };
    return out;
}
