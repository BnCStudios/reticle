//! Scoped PRE/copy geometry after normal document layout. Style and ink
//! proofs are deliberately separate: exclusion at the current aperture
//! does not certify the stored highlight's pixels or authorize scrolling.
const std = @import("std");
const layout = @import("layout");
const attachment = @import("source_attachment.zig");

pub const Rect = attachment.Rect64;
pub const hold = error.UnprovedInitialScrollMaterial;
const unit = layout.subpixels_per_px;

fn valid(box: Rect) bool {
    return box.width != 0 and box.height != 0 and
        @as(u64, box.x) + box.width < std.math.maxInt(u32) and @as(u64, box.y) + box.height < std.math.maxInt(u32);
}

pub fn screen(options: layout.Options) !Rect {
    if (options.scroll_y != 0) return hold;
    const width = std.math.mul(u32, options.width, unit) catch return hold;
    const height = std.math.mul(u32, options.height, unit) catch return hold;
    const viewport: Rect = .{ .x = 0, .y = 0, .width = width, .height = height };
    if (!valid(viewport)) return hold;
    return viewport;
}

pub fn intersection(a: Rect, b: Rect) ?Rect {
    if (!valid(a) or !valid(b)) return null;
    const x = @max(a.x, b.x);
    const y = @max(a.y, b.y);
    const right = @min(a.x + a.width, b.x + b.width);
    const bottom = @min(a.y + a.height, b.y + b.height);
    if (x >= right or y >= bottom) return null;
    return .{ .x = x, .y = y, .width = right - x, .height = bottom - y };
}

/// A physical host proof and the native visibility APIs must agree. The
/// whole rounded scrollport is an outer bound; a row may protrude inside
/// that host, so row-rectangle exclusion by itself is not sufficient.
/// Even when the host is entirely excluded, do not admit hits or dispose
/// of the authored owner. A different viewport needs a newly bound Frame.
pub fn provesOffscreenPort(port: layout.Box, row: layout.Box, intended_clip: Rect, options: layout.Options) !bool {
    const aperture = try screen(options);
    const actual_port = try attachment.usedRect(port);
    if (!valid(intended_clip) or !std.meta.eql(actual_port, intended_clip) or
        port.continuations != null or row.continuations != null)
        return hold;
    if (intersection(aperture, intended_clip) != null) return false;
    return port.visible == null and row.visible == null and !port.visible_text_overflow and
        !row.visible_text_overflow and !row.actionable;
}

pub const TextOffer = struct {
    x: u32,
    top: u32,
    advance: u32,
    strut: u32,

    /// The text measured inside the formatting context and the emitted
    /// run must have the same physical axes and source ownership. Merely
    /// having the same number of letters/width is not sufficient.
    pub fn verify(offer: TextOffer, row_source: u32, line: layout.Line) !void {
        const native = line.font orelse return hold;
        if (row_source == 0 or line.node_id != row_source or line.byte_end <= line.byte_start or native.face_id == 0 or
            offer.advance == 0 or offer.strut == 0 or native.x_64 != offer.x or native.top_64 != offer.top or
            native.advance_64 != offer.advance or native.line_height_64 != offer.strut or
            native.baseline_64 < offer.top or native.baseline_64 > @as(i64, offer.top) + offer.strut or
            native.justification_slots != 0 or native.justification_64 != 0) return hold;
    }
};

pub const HitPoint = struct { x: u32, y: u32 };

/// Pick a device-coordinate interior hit that is actually inside this
/// fixed-point aperture, including fractionally positioned controls. A
/// zero-area or subpixel-visible region cannot invent a point for Frame.hit.
pub fn interiorHit(clip: Rect, options: layout.Options) !HitPoint {
    const area = try screen(options);
    const visible = intersection(area, clip) orelse return hold;
    if (!std.meta.eql(visible, clip)) return hold;
    const x = (clip.x + clip.width / 2) / unit;
    const y = (clip.y + clip.height / 2) / unit;
    if (@as(u64, x) * unit < clip.x or @as(u64, y) * unit < clip.y or
        @as(u64, x) * unit >= @as(u64, clip.x) + clip.width or
        @as(u64, y) * unit >= @as(u64, clip.y) + clip.height) return hold;
    return .{ .x = x, .y = y };
}

fn fixedBox(id: u32, rect: layout.Rect) layout.Box {
    return .{ .id = id, .rect = rect, .visible = null, .first_line = 0, .line_count = 1, .actionable = false };
}

test "only the whole excluded scrollport proves no initial paint" {
    var port = fixedBox(11, .{ .x = 742, .y = 863, .width = 470, .height = 200 });
    const row = fixedBox(14, .{ .x = 742, .y = 903, .width = 494, .height = 20 });
    const bounds = try attachment.usedRect(port);
    try std.testing.expect(try provesOffscreenPort(port, row, bounds, .{ .width = 1280, .height = 800 }));
    try std.testing.expect(!try provesOffscreenPort(port, row, bounds, .{ .width = 1280, .height = 864 }));
    try std.testing.expect(!try provesOffscreenPort(port, row, bounds, .{ .width = 1280, .height = 1000 }));
    port.visible_text_overflow = true;
    try std.testing.expect(!try provesOffscreenPort(port, row, bounds, .{ .width = 1280, .height = 800 }));
    try std.testing.expectError(hold, provesOffscreenPort(port, row, bounds, .{ .width = 1280, .height = 800, .scroll_y = 64 }));
    var wrong = bounds;
    wrong.x += 1;
    try std.testing.expectError(hold, provesOffscreenPort(port, row, wrong, .{ .width = 1280, .height = 800 }));
}

test "center hit must truly exist in the clipped fixed-point aperture" {
    const opts: layout.Options = .{ .width = 1200, .height = 800 };
    try std.testing.expectEqual(HitPoint{ .x = 1196, .y = 545 }, try interiorHit(.{
        .x = 1192 * 64 + 16,
        .y = 539 * 64,
        .width = 496,
        .height = 12 * 64,
    }, opts));
    try std.testing.expectError(hold, interiorHit(.{ .x = 1199 * 64 + 50, .y = 500 * 64, .width = 14, .height = 64 }, opts));
    try std.testing.expectError(hold, interiorHit(.{ .x = 1199 * 64 + 50, .y = 500 * 64, .width = 15, .height = 64 }, opts));
}

test "uncut width without real same-owner visual positions does not certify a line" {
    const offer: TextOffer = .{ .x = 1000, .top = 2000, .advance = 1770, .strut = 1280 };
    var line: layout.Line = .{
        .node_id = 45,
        .byte_start = 0,
        .byte_end = 10,
        .rect = .{ .x = 15, .y = 31, .width = 28, .height = 20 },
        .font = .{ .face_id = 24, .font_px = 14, .baseline_64 = 2931, .x_64 = 1000, .advance_64 = 1770, .top_64 = 2000, .line_height_64 = 1280 },
    };
    try offer.verify(45, line);
    try std.testing.expectError(hold, offer.verify(44, line));
    line.font.?.x_64 += 1;
    try std.testing.expectError(hold, offer.verify(45, line));
    line.font.?.x_64 -= 1;
    line.font.?.baseline_64 = 3281;
    try std.testing.expectError(hold, offer.verify(45, line));
}
