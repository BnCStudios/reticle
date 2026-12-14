//! A settled, selected negative response is neither a positive image
//! nor a pending resource. Its geometry can be retained only when the
//! native initial paint aperture is demonstrably disjoint from its ink.
const std = @import("std");
const layout = @import("layout");
const cascade = @import("cascade");

pub const Response = struct {
    path: []const u8,
    status: cascade.StaticBackground.MissingStatus,

    pub fn eql(a: Response, b: Response) bool {
        return a.status == b.status and std.mem.eql(u8, a.path, b.path);
    }
};

pub const Error = error{UnprovedResponsiveImagePaint};

/// The caller must independently certify the exact in-flow source owner,
/// computed geometry and untransformed ancestor chain. This check only
/// concerns the final native viewport and the conservative box bound.
pub fn proveInitialOutside(
    box: layout.Box,
    opts: layout.Options,
    used_inline_64: u32,
    used_block_64: u32,
) Error!void {
    const raw = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const inline_64 = if (box.horizontal) |axis| axis.width_px64 else @as(u64, box.rect.width) * layout.subpixels_per_px;
    if (opts.scroll_y != 0 or box.visible != null or box.visible_precise != null or box.actionable or
        box.continuations != null or box.line_count != 0 or box.visible_text_overflow or
        used_inline_64 == 0 or used_block_64 == 0 or used_inline_64 != inline_64 or used_block_64 > raw.height_64 or
        @as(u64, raw.y_64) < (@as(u64, opts.height) + 1) * layout.subpixels_per_px)
        return error.UnprovedResponsiveImagePaint;
}

test "response identity includes exact selected route and settled status" {
    const held: Response = .{ .path = "/media/800.jpg", .status = .not_found };
    try std.testing.expect(held.eql(.{ .path = "/media/800.jpg", .status = .not_found }));
    try std.testing.expect(!held.eql(.{ .path = "/media/600.jpg", .status = .not_found }));
    try std.testing.expect(!held.eql(.{ .path = "/media/800.jpg", .status = .gone }));
}

test "only a positive exact unfragmented box outside the initial 800px aperture can omit broken ink" {
    const opts: layout.Options = .{ .width = 1280, .height = 800 };
    const box: layout.Box = .{ .id = 7, .rect = .{ .x = 0, .y = 1696, .width = 506, .height = 254 },
        .visible = null, .first_line = 0, .line_count = 0, .actionable = false,
        .horizontal = .{ .x_px64 = 0, .width_px64 = 32405, .content_px64 = 32405 },
        .precise = .{ .y_64 = 1696 * 64, .height_64 = 16202 } };
    try proveInitialOutside(box, opts, 32405, 16202);
    try std.testing.expectError(error.UnprovedResponsiveImagePaint, proveInitialOutside(box, opts, 32404, 16202));
    try std.testing.expectError(error.UnprovedResponsiveImagePaint, proveInitialOutside(box, opts, 32405, 16203));
    var visible = box;
    visible.visible = box.rect;
    try std.testing.expectError(error.UnprovedResponsiveImagePaint, proveInitialOutside(visible, opts, 32405, 16202));
    var edge = box;
    edge.precise.?.y_64 = 800 * 64;
    try std.testing.expectError(error.UnprovedResponsiveImagePaint, proveInitialOutside(edge, opts, 32405, 16202));
    var scrolled = opts;
    scrolled.scroll_y = 1;
    try std.testing.expectError(error.UnprovedResponsiveImagePaint, proveInitialOutside(box, scrolled, 32405, 16202));
}
