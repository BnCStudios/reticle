//! Used geometry for a single-document-owned Grid card expanding inside its
//! ordinary marker-free list. Negative margins retain their real signed
//! meaning across Flow -> Grid -> positioned generated decoration.
const std = @import("std");
const unit: u32 = 64;
const max: u32 = 4096 * unit;

pub const Error = error{UnsupportedOwnedGridCard};
pub const Rect = struct { x: u32, y: u32, width: u32, height: u32 };
pub const Insets = struct { top: u32 = 0, right: u32 = 0, bottom: u32 = 0, left: u32 = 0 };
pub const BlockFlow = struct { y: u32, height: u32, collapsed_before: i32 };
pub const Side = enum { left, right };
pub const Role = enum { none, list, carrier, card };

/// A symmetric negative margin on both inline edges on an auto-width card.
/// The box may exceed its LI; it may not escape the proven page rectangle.
pub fn inlineEdges(parent_x: u32, parent_width: u32, bleed: u32, page_width: u32) Error!struct { x: u32, width: u32 } {
    if (bleed == 0 or bleed > 128 * unit or parent_x < bleed or parent_width == 0 or page_width > max or
        @as(u64, parent_x) + parent_width + bleed > page_width)
        return error.UnsupportedOwnedGridCard;
    return .{ .x = parent_x - bleed, .width = parent_width + 2 * bleed };
}

/// The sole child has a negative leading strut. The strut collapses
/// through an undecorated list item, but a top border separates margins.
pub fn cardFlow(parent_top_border: u32, negative_margin: u32, child_height: u32) Error!BlockFlow {
    if (negative_margin > 4 * unit or child_height > max or parent_top_border > 4 * unit or child_height == 0 or
        (parent_top_border != 0 and parent_top_border < negative_margin))
        return error.UnsupportedOwnedGridCard;
    if (parent_top_border == 0) return .{ .y = 0, .height = child_height, .collapsed_before = -@as(i32, @intCast(negative_margin)) };
    const y = parent_top_border - negative_margin;
    return .{ .y = y, .height = child_height + y, .collapsed_before = 0 };
}

/// Physical side and definite width on the real positioned padding box.
/// Vertical insets are both auto-size top:0 / bottom:0, not a made-up image
/// centering transform; the background chooses its own object alignment.
pub fn pseudoViewport(host: Rect, edges: Insets, side: Side, inset: u32, width: u32) Error!Rect {
    if (host.width > max or host.height > max or host.width == 0 or host.height == 0 or
        @as(u64, edges.left) + edges.right >= host.width or @as(u64, edges.top) + edges.bottom >= host.height or
        width == 0 or width > 128 * unit or inset > 128 * unit or
        @as(u64, host.x) + host.width > max or @as(u64, host.y) + host.height > std.math.maxInt(u32))
        return error.UnsupportedOwnedGridCard;
    const padding_width = host.width - edges.left - edges.right;
    if (width + inset > padding_width) return error.UnsupportedOwnedGridCard;
    const x = switch (side) {
        .left => host.x + edges.left + inset,
        .right => host.x + edges.left + padding_width - inset - width,
    };
    return .{ .x = x, .y = host.y + edges.top, .width = width, .height = host.height - edges.top - edges.bottom };
}

test "symmetric negative inline expansion and leading collapse derive the intact product row" {
    const x = try inlineEdges(1536, 78848, 1536, 81920);
    try std.testing.expectEqual(@as(u32, 0), x.x);
    try std.testing.expectEqual(@as(u32, 81920), x.width);
    const xwide = try inlineEdges(7168, 88064, 2048, 102400);
    try std.testing.expectEqual(@as(u32, 5120), xwide.x);
    try std.testing.expectEqual(@as(u32, 92160), xwide.width);
    try std.testing.expectEqualDeep(BlockFlow{ .y = 0, .height = 4864, .collapsed_before = 0 }, try cardFlow(128, 128, 4864));
    try std.testing.expectEqualDeep(BlockFlow{ .y = 0, .height = 4864, .collapsed_before = -128 }, try cardFlow(0, 128, 4864));
    try std.testing.expectError(error.UnsupportedOwnedGridCard, inlineEdges(1535, 78848, 1536, 81920));
    try std.testing.expectError(error.UnsupportedOwnedGridCard, cardFlow(64, 128, 4864));
}

test "two absolutely positioned generated slots use the border-excluded containing box" {
    const at: Rect = .{ .x = 0, .y = 55491, .width = 81920, .height = 4864 };
    const e: Insets = .{ .left = 192, .right = 192, .top = 128, .bottom = 128 };
    try std.testing.expectEqualDeep(Rect{ .x = 1728, .y = 55619, .width = 2048, .height = 4608 }, try pseudoViewport(at, e, .left, 1536, 2048));
    try std.testing.expectEqualDeep(Rect{ .x = 78144, .y = 55619, .width = 2048, .height = 4608 }, try pseudoViewport(at, e, .right, 1536, 2048));
    try std.testing.expectError(error.UnsupportedOwnedGridCard, pseudoViewport(at, e, .left, 1536, 81920));
}
