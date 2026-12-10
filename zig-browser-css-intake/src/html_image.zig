//! Size resolution for the closed decoded HTML replaced-image profile.
const std = @import("std");
const cascade = @import("cascade");

pub const Error = error{UnsupportedHtmlImageSizing};
pub const Axis = struct {
    css_authored: bool = false,
    hint: ?u32 = null,
    css: ?u32 = null,
};
pub const Size = struct { width: u32, height_64: u32 };

pub fn attrsDimension(raw: []const u8) Error!u32 {
    if (raw.len == 0 or raw.len > 4) return error.UnsupportedHtmlImageSizing;
    for (raw) |byte| if (!std.ascii.isDigit(byte)) return error.UnsupportedHtmlImageSizing;
    const n = std.fmt.parseInt(u32, raw, 10) catch return error.UnsupportedHtmlImageSizing;
    if (n == 0 or n > 4096) return error.UnsupportedHtmlImageSizing;
    return n;
}

pub fn resolve(w: Axis, h: Axis, max_width: ?cascade.Width, available: u32, intrinsic: struct { w: f64, h: f64, has_dimensions: bool }) Error!Size {
    const authored_w = w.css orelse if (!w.css_authored) w.hint else null;
    const authored_h = h.css orelse if (!h.css_authored) h.hint else null;
    if (intrinsic.w <= 0 or intrinsic.h <= 0) return error.UnsupportedHtmlImageSizing;
    // Natural ratio of a successfully loaded image wins over the HTML
    // hint ratio. If neither axis constrains a ratio-only SVG, the full
    // CSS Images default object sizing algorithm is outside this profile.
    var physical_w: f64 = if (authored_w) |value| @floatFromInt(value) else if (authored_h) |value|
        @as(f64, @floatFromInt(value)) * intrinsic.w / intrinsic.h
    else if (intrinsic.has_dimensions)
        intrinsic.w
    else
        return error.UnsupportedHtmlImageSizing;
    if (max_width) |value| {
        const limit: u32 = switch (value) {
            .px => |p| p,
            .percent => |p| switch (p) {
                100 => available,
                else => return error.UnsupportedHtmlImageSizing,
            },
            else => return error.UnsupportedHtmlImageSizing,
        };
        physical_w = @min(physical_w, @as(f64, @floatFromInt(limit)));
    }
    // Separate x/y evidence: this bounded path accepts only a whole-CSS-
    // pixel inline metric, but keeps vertical ratio precision at LayoutUnit.
    if (!std.math.isFinite(physical_w) or physical_w < 1 or physical_w > 4096 or physical_w != @floor(physical_w))
        return error.UnsupportedHtmlImageSizing;
    // Only the auto computed height tracks a max-width clamp. An explicit
    // height still governs even when the used width is independently limited.
    const physical_h: f64 = if (authored_h) |value| @floatFromInt(value) else physical_w * intrinsic.h / intrinsic.w;
    const height_64 = @floor(physical_h * 64);
    if (!std.math.isFinite(height_64) or height_64 < 64 or height_64 > 4096 * 64)
        return error.UnsupportedHtmlImageSizing;
    return .{ .width = @intFromFloat(physical_w), .height_64 = @intFromFloat(height_64) };
}

test "auto height follows natural preferred ratio and clamped width rather than presentation hints" {
    const measured = try resolve(.{ .css = 160, .hint = 15 }, .{ .css_authored = true, .hint = 3 }, .{ .percent = 100 }, 100, .{ .w = 455, .h = 137, .has_dimensions = true });
    try std.testing.expectEqual(Size{ .width = 100, .height_64 = 1927 }, measured);
    const explicit = try resolve(.{ .css = 160 }, .{ .css = 29 }, .{ .percent = 100 }, 100, .{ .w = 455, .h = 137, .has_dimensions = true });
    try std.testing.expectEqual(Size{ .width = 100, .height_64 = 1856 }, explicit);
}
