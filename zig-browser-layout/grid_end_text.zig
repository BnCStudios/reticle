//! Closed inline-end text geometry. A transparent contributor is real
//! in-flow text; only the overlap permission concerns paint polarity.
const std = @import("std");
const grid = @import("grid_tracks.zig");

pub const Paint = enum { ink, transparent };
pub const Error = error{UnsupportedGridScope};

pub fn offset(area_64: u32, min_64: u32, max_64: u32) Error!u32 {
    if (min_64 != max_64 or max_64 == 0 or max_64 > area_64) return error.UnsupportedGridScope;
    return area_64 - max_64;
}

pub fn sameCellPair(a: Paint, b: Paint, ac: grid.Cell, bc: grid.Cell, ai: grid.Item, bi: grid.Item, ar: grid.Rect, br: grid.Rect) bool {
    return a != b and ai.column_span == 1 and ai.row_span == 1 and bi.column_span == 1 and bi.row_span == 1 and
        std.meta.eql(ac, bc) and std.meta.eql(ar, br);
}

test "END consumes an entire proved nowrap contribution on the same subpixel lattice" {
    try std.testing.expectEqual(@as(u32, 576), try offset(800, 224, 224));
    try std.testing.expectEqual(@as(u32, 0), try offset(800, 800, 800));
    try std.testing.expectError(error.UnsupportedGridScope, offset(800, 224, 800));
    try std.testing.expectError(error.UnsupportedGridScope, offset(799, 800, 800));
    try std.testing.expectError(error.UnsupportedGridScope, offset(800, 0, 0));
}
