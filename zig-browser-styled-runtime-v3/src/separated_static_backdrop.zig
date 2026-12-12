//! Conservative aperture check for a full-width, viewport-top reader.
//! This does not derive material support, authorize a paint command, or
//! model a blur kernel. The caller supplies the actual mirrored crop and
//! independently bounded native ink at the ordered reader.
const std = @import("std");

pub fn belowCrop(crop_height: u32, ink_top: f64, edge_slop_px: f64) bool {
    return crop_height > 0 and std.math.isFinite(ink_top) and std.math.isFinite(edge_slop_px) and
        edge_slop_px >= 0 and edge_slop_px <= 2 and
        ink_top > @as(f64, @floatFromInt(crop_height)) + edge_slop_px;
}

test "fractional ink entering the conservative crop is held" {
    try std.testing.expect(belowCrop(64, 160.0, 1));
    try std.testing.expect(belowCrop(64, 65.015625, 1));
    try std.testing.expect(!belowCrop(64, 65.0, 1));
    try std.testing.expect(!belowCrop(64, 63.984375, 1));
    try std.testing.expect(!belowCrop(64, std.math.inf(f64), 1));
    try std.testing.expect(!belowCrop(64, std.math.nan(f64), 1));
    try std.testing.expect(!belowCrop(64, 160.0, -1));
    try std.testing.expect(!belowCrop(0, 160.0, 1));
}
