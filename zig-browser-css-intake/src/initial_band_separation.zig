//! Signed separation of independently owned formatting bands after layout.
//! No CSS values, DOM assumptions, hit order or source authority are inferred
//! here. A caller must prove those before submitting the complete supports.
const guard = error.UnprovedInitialBandSeparation;
pub const Band = struct { top64: i64, bottom64: i64 };
pub fn verify(front: []const Band, sections: []const Band, fresh: bool, scroll64: i64) !void {
    if (!fresh or scroll64 != 0 or front.len == 0 or front.len > 64 or sections.len == 0 or sections.len > 16)
        return guard;
    var end: i64 = 0;
    for (front) |ink| {
        if (ink.top64 > ink.bottom64 or ink.top64 < -32768 * 64 or ink.bottom64 > 32768 * 64) return guard;
        end = @max(end, ink.bottom64);
    }
    for (sections) |box| {
        if (box.top64 < end or box.bottom64 <= box.top64 or box.bottom64 > 32768 * 64) return guard;
        end = box.bottom64;
    }
}
const std = @import("std");
test "signed coverage, source order and phase matter; touching bands do not intersect" {
    const front = [_]Band{ .{ .top64 = 0, .bottom64 = 64 * 64 }, .{ .top64 = -64, .bottom64 = 61 * 64 } };
    var sections = [_]Band{ .{ .top64 = 64 * 64, .bottom64 = 350 * 64 }, .{ .top64 = 350 * 64, .bottom64 = 900 * 64 } };
    try verify(&front, &sections, true, 0);
    try std.testing.expectError(guard, verify(&front, &sections, false, 0));
    try std.testing.expectError(guard, verify(&front, &sections, true, 1));
    sections[0].top64 -= 1;
    try std.testing.expectError(guard, verify(&front, &sections, true, 0));
    sections[0].top64 += 1;
    sections[1].top64 -= 1;
    try std.testing.expectError(guard, verify(&front, &sections, true, 0));
}
