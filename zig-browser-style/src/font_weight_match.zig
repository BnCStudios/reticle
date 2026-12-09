//! Static faces of one already selected family, width and style.
//! CSS Fonts 4 font matching order: https://www.w3.org/TR/css-fonts-4/#font-matching-algorithm
//! Returns a real registered face, not a synthesized weight or variable axis.
const std = @import("std");

pub const Candidate = struct { id: u32, weight: f64 };
const Order = struct { tier: u2, value: f64 };

pub fn select(desired: f64, available: []const Candidate) ?Candidate {
    if (!valid(desired)) return null;
    var result: ?Candidate = null;
    var best: Order = undefined;
    for (available) |face| {
        if (!valid(face.weight)) continue;
        const next = order(desired, face.weight);
        if (result == null or next.tier < best.tier or (next.tier == best.tier and next.value < best.value)) {
            best = next;
            result = face;
        }
    }
    return result;
}

fn valid(weight: f64) bool {
    return std.math.isFinite(weight) and weight >= 1 and weight <= 1000;
}

fn order(desired: f64, weight: f64) Order {
    if (desired < 400) return if (weight <= desired) .{ .tier = 0, .value = -weight } else .{ .tier = 1, .value = weight };
    if (desired > 500) return if (weight >= desired) .{ .tier = 0, .value = weight } else .{ .tier = 1, .value = -weight };
    if (weight >= desired and weight <= 500) return .{ .tier = 0, .value = weight };
    if (weight < desired) return .{ .tier = 1, .value = -weight };
    return .{ .tier = 2, .value = weight };
}

test "real 400 and 700 weights honor inclusive 500 pivot and exact fractional requests" {
    const real = [_]Candidate{ .{ .id = 2, .weight = 700 }, .{ .id = 1, .weight = 400 } };
    for ([_]f64{ 1, 399.9, 400, 449.5, 500 }) |weight|
        try std.testing.expectEqual(Candidate{ .id = 1, .weight = 400 }, select(weight, &real).?);
    for ([_]f64{ 500.0001, 650, 700, 1000 }) |weight|
        try std.testing.expectEqual(Candidate{ .id = 2, .weight = 700 }, select(weight, &real).?);
    try std.testing.expectEqual(Candidate{ .id = 1, .weight = 400 }, select(700, real[1..]).?);
}

test "weight search uses directional buckets rather than nearest arithmetic" {
    const real = [_]Candidate{
        .{ .id = 1, .weight = 200 },
        .{ .id = 2, .weight = 380 },
        .{ .id = 3, .weight = 501 },
        .{ .id = 4, .weight = 499 },
        .{ .id = 5, .weight = 900 },
    };
    try std.testing.expectEqual(@as(u32, 1), select(379, &real).?.id);
    try std.testing.expectEqual(@as(u32, 4), select(400, &real).?.id);
    try std.testing.expectEqual(@as(u32, 4), select(500, &real).?.id);
    try std.testing.expectEqual(@as(u32, 5), select(501.1, &real).?.id);
    try std.testing.expectEqual(@as(u32, 3), select(500.5, &real).?.id);
    try std.testing.expectEqual(@as(u32, 2), select(500, real[0..3]).?.id);
}

test "valid exact weight wins and duplicate weights preserve registry order" {
    const faces = [_]Candidate{ .{ .id = 100, .weight = 550 }, .{ .id = 50, .weight = 550 }, .{ .id = 44, .weight = 550.5 } };
    try std.testing.expectEqual(@as(u32, 100), select(550, &faces).?.id);
    try std.testing.expectEqual(@as(u32, 44), select(550.5, &faces).?.id);
}

test "unsupported and empty requests fail and malformed candidates do not win" {
    const faces = [_]Candidate{ .{ .id = 1, .weight = std.math.nan(f64) }, .{ .id = 2, .weight = 400 } };
    for ([_]f64{ 0, 1000.001, std.math.inf(f64), std.math.nan(f64) }) |bad|
        try std.testing.expectEqual(null, select(bad, &faces));
    try std.testing.expectEqual(null, select(400, &.{}));
    try std.testing.expectEqual(@as(u32, 2), select(400, &faces).?.id);
}
