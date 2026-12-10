//! Bounded intrinsic row prototype. The caller supplies used px64 inputs
//! after CSS resolution and establishes a fixed viewport containing block.
//! It does not publish a browser frame or infer authored visibility.
const std = @import("std");
pub const unit = 64;

pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
/// The fixed solver emits viewport-local coordinates, whereas the native
/// frame stores paint geometry in document space. Preserve subpixels and
/// reject overflow; do not permit an individual fixed overlay to determine
/// the root scroll extent.
pub fn documentRect(viewport: Rect, root_scroll_y: u32) !Rect {
    const scroll_64 = std.math.mul(u32, root_scroll_y, unit) catch return error.UnprovedScrollOrigin;
    const y = std.math.add(u32, viewport.y, scroll_64) catch return error.UnprovedScrollOrigin;
    _ = std.math.add(u32, y, viewport.height) catch return error.UnprovedScrollOrigin;
    var result = viewport;
    result.y = y;
    return result;
}

pub const Sides = struct { left: u32 = 0, right: u32 = 0, top: u32 = 0, bottom: u32 = 0 };
pub const Item = struct { width: u32, height: u32, margins: Sides = .{} };
pub const Input = struct {
    viewport_width: u32,
    viewport_height: u32,
    end: u32,
    bottom: u32,
    inset: Sides,
    gap: u32 = 0,
};

pub fn wholeDevice1x(width: f64) !u32 {
    if (!std.math.isFinite(width) or width < 0 or width > 32768) return error.UnprovedLength;
    return @intFromFloat(if (width == 0) 0 else @max(1, @floor(width)));
}

pub fn positiveMargin(value: f64) !u32 {
    if (!std.math.isFinite(value) or value < 0 or value > 4096) return error.UnprovedLength;
    return @intFromFloat(value * unit);
}

/// An auto-sized row with its full intrinsic width available. No flex
/// shrink/expansion, line wrapping, auto margins or positioned descendants.
pub fn layout(input: Input, items: []const Item, out: []Rect) !Rect {
    if (items.len == 0 or items.len > 16 or out.len != items.len or
        input.viewport_width > 4096 * unit or input.viewport_height > 4096 * unit)
        return error.UnprovedRow;
    var inline_size: u64 = @as(u64, input.gap) * (items.len - 1);
    var block_size: u64 = 0;
    for (items) |item| {
        inline_size += @as(u64, item.width) + item.margins.left + item.margins.right;
        block_size = @max(block_size, @as(u64, item.height) + item.margins.top + item.margins.bottom);
    }
    const width: u64 = inline_size + input.inset.left + input.inset.right;
    const height: u64 = block_size + input.inset.top + input.inset.bottom;
    if (width + input.end > input.viewport_width or height + input.bottom > input.viewport_height)
        return error.UnprovedAvailableSpace;
    const x: u32 = @intCast(input.viewport_width - input.end - width);
    const y: u32 = @intCast(input.viewport_height - input.bottom - height);
    const box: Rect = .{ .x = x, .y = y, .width = @intCast(width), .height = @intCast(height) };
    var cursor = x + input.inset.left;
    for (items, out, 0..) |item, *placed, i| {
        const used_block: u32 = item.height + item.margins.top + item.margins.bottom;
        placed.* = .{
            .x = cursor + item.margins.left,
            .y = y + input.inset.top + @as(u32, @intCast((block_size - used_block) / 2)) + item.margins.top,
            .width = item.width,
            .height = item.height,
        };
        cursor += item.margins.left + item.width + item.margins.right;
        if (i + 1 != items.len) cursor += input.gap;
    }
    return box;
}

test "exact late rounding creates a fractional fixed row without moving siblings" {
    const line = try wholeDevice1x(4.8);
    const leading = try positiveMargin(4.08);
    var out: [2]Rect = undefined;
    const rect = try layout(.{
        .viewport_width = 1280 * unit,
        .viewport_height = 800 * unit,
        .end = 16 * unit,
        .bottom = 16 * unit,
        .inset = .{ .left = 13 * unit, .right = 13 * unit, .top = 9 * unit, .bottom = 9 * unit },
    }, &.{
        .{ .width = 16 * unit, .height = 16 * unit, .margins = .{ .top = 4 * unit, .bottom = 4 * unit } },
        .{ .width = line * 2 * unit, .height = line * unit, .margins = .{ .left = leading } },
    }, &out);
    try std.testing.expectEqual(Rect{ .x = 77435, .y = 47488, .width = 3461, .height = 2688 }, rect);
    try std.testing.expectEqual(Rect{ .x = 78267, .y = 48320, .width = 1024, .height = 1024 }, out[0]);
    try std.testing.expectEqual(Rect{ .x = 79552, .y = 48704, .width = 512, .height = 256 }, out[1]);
}

test "fixed overlay retains its viewport y, x and fractional geometry at every proved offset" {
    const viewport = Rect{ .x = 77435, .y = 26943, .width = 3461, .height = 2688 };
    for ([_]u32{ 0, 160, 228 }) |offset| {
        const document = try documentRect(viewport, offset);
        try std.testing.expectEqual(viewport.x, document.x);
        try std.testing.expectEqual(viewport.y, document.y - offset * unit);
        try std.testing.expectEqual(viewport.height, document.height);
        try std.testing.expectEqual(viewport.width, document.width);
    }
}

test "fixed overlay projection checks both origin and bottom arithmetic" {
    try std.testing.expectError(error.UnprovedScrollOrigin, documentRect(.{
        .x = 0,
        .y = 0,
        .width = 1,
        .height = 1,
    }, std.math.maxInt(u32)));
    try std.testing.expectError(error.UnprovedScrollOrigin, documentRect(.{
        .x = 0,
        .y = std.math.maxInt(u32) - 128,
        .width = 1,
        .height = 128,
    }, 1));
}
