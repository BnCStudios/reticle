const std = @import("std");
const native = @import("rgb_matte.zig");
const controls = @embedFile("verified-pixels.bin");

test "exact captured mattes match all eligible native RGB and hold partial inset" {
    try std.testing.expectEqual(@as(usize, 18_792 * 11), controls.len);
    var accepted: usize = 0;
    var held: usize = 0;
    var partial: usize = 0;
    var i: usize = 0;
    while (i < controls.len) : (i += 11) {
        const lane = switch (controls[i]) {
            0 => native.OwnerPaint.solid_only,
            1 => native.OwnerPaint.raster_without_inset,
            2 => native.OwnerPaint.raster_with_inset,
            else => return error.InvalidControlEncoding,
        };
        const alpha = controls[i + 1];
        const src = controls[i + 2 ..][0..3].*;
        const dst = controls[i + 5 ..][0..3].*;
        const expected = controls[i + 8 ..][0..3].*;
        const result = native.overOpaque(lane, src, alpha, dst);
        if (lane == .raster_with_inset and alpha != 0 and alpha != 255) {
            try std.testing.expectError(error.UnprovedPartialInset, result);
            held += 1;
        } else {
            if (alpha != 0 and alpha != 255) partial += 1;
            try std.testing.expectEqual(expected, try result);
            accepted += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 18_522), accepted);
    try std.testing.expectEqual(@as(usize, 270), held);
    try std.testing.expectEqual(@as(usize, 720), partial);
}
