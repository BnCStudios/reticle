//! Concrete object geometry of a verified hosted SVG in an ordinary CSS box.
//! This bounded leaf uses exact 1/64 CSS pixel coordinates. A source viewBox
//! is not the box, and a letterbox is not available space for source ink.
const std = @import("std");
const refusal = error.UnprovedHostedSvgObjectFit;

pub const Natural = struct { w: u16, h: u16 };
pub const Rect = struct { x: i64, y: i64, w: u32, h: u32 };

/// The current hosted parser establishes default centered meet. A distinct
/// intrinsic ratio versus its viewBox has two layers of placement rather
/// than the single exact aperture below, and must remain held here.
pub fn natural(width: f64, height: f64, view_width: f64, view_height: f64, explicit_dimensions: bool) !Natural {
    for ([_]f64{ width, height, view_width, view_height }) |n| {
        if (!std.math.isFinite(n) or n <= 0 or n > 4096) return refusal;
    }
    if (!explicit_dimensions or @trunc(width) != width or @trunc(height) != height or
        @trunc(view_width) != view_width or @trunc(view_height) != view_height or
        width * view_height != height * view_width) return refusal;
    return .{ .w = @intFromFloat(width), .h = @intFromFloat(height) };
}

fn exactDivide(n: u64, d: u64) !u32 {
    if (d == 0 or n % d != 0) return refusal;
    return std.math.cast(u32, n / d) orelse refusal;
}

pub fn centeredContain(box: Rect, ratio: Natural) !Rect {
    if (box.w == 0 or box.h == 0 or box.w > 4096 * 64 or box.h > 4096 * 64 or
        ratio.w == 0 or ratio.h == 0 or box.x < 0 or box.y < 0 or
        box.x > std.math.maxInt(i32) or box.y > std.math.maxInt(i32)) return refusal;
    const w_at_h = @as(u64, box.h) * ratio.w;
    const h_at_w = @as(u64, box.w) * ratio.h;
    const size: struct { w: u32, h: u32 } = if (h_at_w <= w_at_h)
        .{ .w = box.w, .h = try exactDivide(h_at_w, ratio.w) }
    else
        .{ .w = try exactDivide(w_at_h, ratio.h), .h = box.h };
    if (size.w == 0 or size.h == 0 or size.w > box.w or size.h > box.h or
        (box.w - size.w) % 2 != 0 or (box.h - size.h) % 2 != 0) return refusal;
    return .{
        .x = box.x + (box.w - size.w) / 2,
        .y = box.y + (box.h - size.h) / 2,
        .w = size.w,
        .h = size.h,
    };
}

test "hosted SVG contain keeps a distinct exact clip on both axes and leaves letterbox outside" {
    const box: Rect = .{ .x = 8 * 64, .y = 11 * 64, .w = 127 * 64, .h = 127 * 64 };
    const wide = try natural(200, 100, 40, 20, true);
    const tall = try natural(100, 200, 20, 40, true);
    try std.testing.expectEqualDeep(Rect{ .x = box.x, .y = box.y + 2032, .w = 8128, .h = 4064 }, try centeredContain(box, wide));
    try std.testing.expectEqualDeep(Rect{ .x = box.x + 2032, .y = box.y, .w = 4064, .h = 8128 }, try centeredContain(box, tall));
    try std.testing.expectEqualDeep(box, try centeredContain(box, .{ .w = 1, .h = 1 }));
    try std.testing.expectError(refusal, centeredContain(box, .{ .w = 3, .h = 2 }));
    try std.testing.expectError(refusal, centeredContain(.{ .x = 0, .y = 0, .w = 65, .h = 64 }, .{ .w = 1, .h = 1 }));
    try std.testing.expectError(refusal, natural(200, 100, 40, 40, true));
    try std.testing.expectError(refusal, natural(200, 100, 40, 20, false));
}
