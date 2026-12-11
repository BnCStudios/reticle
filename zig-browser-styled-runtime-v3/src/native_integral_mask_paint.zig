//! Serializes the existing single-event integral SVG mask on an opaque
//! canvas. The caller retains native event ownership and order; this
//! transaction does not authorize grouped effects or linked mask admission.
const std = @import("std");
const intake = @import("intake");
const conic_png = @import("conic_png.zig");

pub const Context = struct {
    in_group: bool,
    rect_count: usize,
    placed_count: usize,
    viewport_width: u32,
    viewport_height: u32,
};

pub fn write(w: *std.Io.Writer, allocator: std.mem.Allocator, mask: *const intake.SvgIntegralMaskPaint, canvas: [4]f32, context: Context) !void {
    if (context.in_group or canvas[3] != 1 or context.rect_count != 0 or context.placed_count != 1 or !mask.ownsOrderedSources())
        return error.UnprovedIntegralSvgMask;
    const backdrop: [3]u8 = .{
        @intFromFloat(@round(canvas[0] * 255)), @intFromFloat(@round(canvas[1] * 255)), @intFromFloat(@round(canvas[2] * 255)),
    };
    const tile = try intake.SvgIntegralMask.render(.{
        .scope = .{ .matched_unique_local_resource = true, .integral_unit_host_identity = true, .user_space_units_on_mask_and_contents = true, .rectangular_hidden_overflow = true, .plain_srgb_opaque_white_consumer_over_opaque_canvas = true },
        .mode = mask.mode,
        .host_origin = mask.host_origin,
        .viewport_width = std.math.cast(u16, context.viewport_width) orelse return error.UnprovedIntegralSvgMask,
        .viewport_height = std.math.cast(u16, context.viewport_height) orelse return error.UnprovedIntegralSvgMask,
        .canvas = backdrop,
        .mask_region = mask.mask_region,
        .target = mask.target,
        .shapes_in_paint_order = mask.shapes[0..mask.count],
    });
    const png = try conic_png.encodePeelRgb(allocator, &tile.pixels, 24, 24);
    defer allocator.free(png);
    const enc = std.base64.standard.Encoder;
    const b64 = try allocator.alloc(u8, enc.calcSize(png.len));
    defer allocator.free(b64);
    _ = enc.encode(b64, png);
    try w.print("<image data-kind=\"native-integral-svg-mask\" x=\"{d}\" y=\"{d}\" width=\"24\" height=\"24\" href=\"data:image/png;base64,{s}\"/>\n", .{ tile.origin.x, tile.origin.y, b64 });
}
