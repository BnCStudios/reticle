//! Independent A8 and RGB checks; all rendered bytes originate from geometry.
const std = @import("std");
const c = @import("contour.zig");
const shape = @import("geometry.zig");
const blur = @import("exterior_shadow");
const width = 760;
const height = 480;
const len = width * height;

fn check(key: []const u8, rendered: []const u8) !void {
    var lines = std.mem.tokenizeScalar(u8, @embedFile("chrome.sha256"), '\n');
    while (lines.next()) |line| {
        const space = std.mem.indexOfScalar(u8, line, ' ') orelse return error.BadReceipt;
        if (!std.mem.eql(u8, key, line[0..space])) continue;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(rendered, &digest, .{});
        const actual = std.fmt.bytesToHex(digest, .lower);
        std.debug.print(" {s}", .{key});
        try std.testing.expectEqualStrings(line[space + 1 ..], &actual);
        return;
    }
    return error.MissingReference;
}

fn mask(box: shape.Contour, out: []u8) !void {
    if (box.x < 0 or box.y < 0) return error.Bounds;
    try c.raster(.{ .x = @intCast(box.x), .y = @intCast(box.y), .w = @intCast(box.width), .h = @intCast(box.height), .radius = @intCast(box.radius) }, width, height, out);
}

test "full A8 apertures including interior and every outside pixel" {
    const boxes = [_][5]u16{
        .{ 40, 64, 610, 363, 16 }, .{ 41, 65, 608, 361, 15 }, .{ 39, 63, 612, 365, 17 },
        .{ 12, 13, 36, 29, 0 },    .{ 8, 17, 52, 29, 2 },     .{ 18, 24, 51, 39, 9 },
        .{ 19, 21, 83, 87, 31 },   .{ 48, 71, 610, 363, 16 }, .{ 29, 41, 610, 363, 16 },
    };
    const out = try std.testing.allocator.alloc(u8, len);
    defer std.testing.allocator.free(out);
    for (boxes, 0..) |b, i| {
        try c.raster(.{ .x = b[0], .y = b[1], .w = b[2], .h = b[3], .radius = b[4] }, width, height, out);
        var key: [32]u8 = undefined;
        try check(try std.fmt.bufPrint(&key, "mask_{d}", .{i}), out);
    }
}

test "bounds and impossible radii refuse without writing" {
    var out: [25]u8 = @splat(69);
    const bad = [_]c.Box{
        .{ .x = 0, .y = 0, .w = 5, .h = 5, .radius = 3 },
        .{ .x = 1, .y = 0, .w = 5, .h = 5, .radius = 2 },
        .{ .x = 0, .y = 1, .w = 5, .h = 5, .radius = 2 },
        .{ .x = 0, .y = 0, .w = 0, .h = 5, .radius = 0 },
    };
    for (bad) |box| {
        try std.testing.expectError(error.Bounds, c.raster(box, 5, 5, &out));
        try std.testing.expectEqual(@as([25]u8, @splat(69)), out);
    }
}

fn prior(x: i32, y: i32) [3]u8 {
    if (x >= 21 and x < 711 and y >= 418 and y < 471) return .{ 157, 111, 87 };
    if (x >= 5 and x < 685 and y >= 47 and y < 115) return .{ 65, 99, 128 };
    return .{ 219, 229, 205 };
}

// Mask intersection precedes tint; SrcOver destination scaling is distinct.
fn outside(outer: u8, hole: u8) u8 {
    const product = @as(u16, outer) * (255 - @as(u16, hole));
    return @intCast((product + 127) / 255);
}
fn retain(d: u8, alpha: u8) u8 {
    return @intCast((@as(u16, d) * (256 - @as(u16, alpha))) >> 8);
}
const Mode = enum { pair, reverse, blur, spread, none };
const Surface = enum { white_rgb, transparent_rgb, transparent_alpha };

test "signed blur, ring and retained sibling bands in both layer orders" {
    const host = shape.Contour{ .x = 40, .y = 64, .width = 610, .height = 363, .radius = 16 };
    const ring = try shape.zeroBlurPlan(host, 1, 0, 0, .diagnostic_inset_one);
    const caster = try shape.casterFor(host, -16, 0, 16);
    if (caster.radius != 0) return error.UnprovedRoundCaster;
    const kernel = try blur.Mask.init(32, @intCast(caster.width), @intCast(caster.height));
    const a = std.testing.allocator;
    const tmp = try a.alloc(u8, len * 3);
    defer a.free(tmp);
    const white = tmp[0..len];
    const cut = tmp[len .. 2 * len];
    const spread = tmp[2 * len ..];
    try mask(host, white);
    try mask(ring.exclude, cut);
    try mask(ring.caster, spread);
    const buf = try a.alloc(u8, len * 3);
    defer a.free(buf);
    for (std.enums.values(Surface)) |surface| {
        const is_white = surface == .white_rgb;
        const alpha = surface == .transparent_alpha;
        for (std.enums.values(Mode)) |kind| {
            if (alpha and kind == .none) continue;
            for (0..len) |i| {
                const x: i32 = @intCast(i % width);
                const y: i32 = @intCast(i / width);
                const clip = if (is_white) cut[i] else white[i];
                const s = blur.maskAlpha(26, outside(spread[i], clip));
                const coverage = kernel.coverage(x - caster.x, y - caster.y, caster.width, caster.height);
                const b = blur.maskAlpha(26, outside(coverage, clip));
                const order: [2]u8 = switch (kind) {
                    .pair => .{ s, b },
                    .reverse => .{ b, s },
                    .blur => .{ 0, b },
                    .spread => .{ 0, s },
                    .none => .{ 0, 0 },
                };
                if (alpha) {
                    buf[i] = order[1] + retain(order[0], order[1]);
                } else {
                    const front = if (is_white) white[i] else 0;
                    for (prior(x, y), 0..) |d, j| buf[i * 3 + j] = front + retain(retain(retain(d, order[0]), order[1]), front);
                }
            }
            var key: [48]u8 = undefined;
            const name = try std.fmt.bufPrint(&key, "{s}_{s}_{s}", .{ if (is_white) "white" else "transparent", @tagName(kind), if (alpha) "alpha" else "rgb" });
            try check(name, buf[0..if (alpha) len else len * 3]);
        }
    }
}
