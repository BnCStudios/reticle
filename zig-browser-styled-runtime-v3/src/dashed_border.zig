//! Bounded initial 1px straight square dashed sides at device scale 1.
//! Reference comparisons target pinned Chromium's fitted hard-dash shape.
const std = @import("std");
const max_side_px = 512;
const scale = 64;
pub fn sameIntegralHorizontal(x: u32, width: u32, x_64: u32, width_64: u32) bool {
    const left: u64 = @as(u64, x) * scale;
    const right: u64 = (@as(u64, x) + width) * scale;
    return x_64 == left and @as(u64, x_64) + width_64 == right;
}

pub const Segment = struct { first_64: u32, end_64: u32 };
pub const Side = struct {
    length: u32,
    count: u32,
    dash: f32,
    gap: f32,
    index: u32 = 0,

    pub fn init(length: u32) ?Side {
        if (length == 0 or length > max_side_px) return null;
        if (length <= 6) return .{ .length = length, .count = 1, .dash = @floatFromInt(length), .gap = 0 };
        const n: f32 = @floatFromInt(length);
        if (length <= 8) {
            const stretch = n / 8;
            return .{ .length = length, .count = 2, .dash = 3 * stretch, .gap = 2 * stretch };
        }
        const low = @divFloor(length + 2, 5);
        const high = low + 1;
        const low_gap = (n - 3 * @as(f32, @floatFromInt(low))) / @as(f32, @floatFromInt(low - 1));
        const high_gap = (n - 3 * @as(f32, @floatFromInt(high))) / @as(f32, @floatFromInt(high - 1));
        const prefer_low = high_gap <= 0 or @abs(low_gap - 2) < @abs(high_gap - 2);
        return .{ .length = length, .count = if (prefer_low) low else high, .dash = 3, .gap = if (prefer_low) low_gap else high_gap };
    }

    pub fn next(it: *Side) ?Segment {
        if (it.index == it.count) return null;
        const x = @as(f32, @floatFromInt(it.index)) * (it.dash + it.gap);
        const first: u32 = @intFromFloat(x * scale);
        it.index += 1;
        return .{
            .first_64 = first,
            .end_64 = if (it.index == it.count) it.length * scale else @intFromFloat((x + it.dash) * scale),
        };
    }
};

test "one-pixel fitted dashes preserve first and last boundaries" {
    var long = Side.init(40).?;
    try std.testing.expectEqual(@as(u32, 8), long.count);
    try std.testing.expectEqualDeep(Segment{ .first_64 = 0, .end_64 = 192 }, long.next().?);
    try std.testing.expectEqualDeep(Segment{ .first_64 = 338, .end_64 = 530 }, long.next().?);
    try std.testing.expectEqualDeep(Segment{ .first_64 = 676, .end_64 = 868 }, long.next().?);
    var short = Side.init(7).?;
    try std.testing.expectEqualDeep(Segment{ .first_64 = 0, .end_64 = 168 }, short.next().?);
    try std.testing.expectEqualDeep(Segment{ .first_64 = 280, .end_64 = 448 }, short.next().?);
    try std.testing.expect(short.next() == null);
    try std.testing.expect(Side.init(max_side_px + 1) == null);
}

test "fractional metadata admits only exactly identical dashed border edges" {
    try std.testing.expect(sameIntegralHorizontal(1172, 40, 1172 * 64, 40 * 64));
    try std.testing.expect(!sameIntegralHorizontal(1172, 40, 1172 * 64 + 1, 40 * 64 - 1));
    try std.testing.expect(!sameIntegralHorizontal(1172, 40, 1172 * 64, 40 * 64 + 1));
    try std.testing.expect(!sameIntegralHorizontal(1172, 40, 1173 * 64, 40 * 64));
    try std.testing.expect(!sameIntegralHorizontal(0xffffffff, 2, 0xffffffff, 128));
}
