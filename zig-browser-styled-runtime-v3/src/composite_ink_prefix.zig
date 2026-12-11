//! Transactional, bounded, opaque device tiles. Replay only known draw order.
//! A missing paint envelope is an error, never assumed to be out of the way.
const std = @import("std");
const cascade = @import("cascade");
const W = @import("backdrop_witness.zig");
const dash = @import("grouped_dashed_ink.zig");

pub const RGB = [3]u8;
pub const Box = W.Rect;
pub const Ink = cascade.ColorCSSOM.OpaqueSdrSourceOver;

pub const Draw = union(enum) {
    opaque_rect: struct { rect: Box, rgb: RGB },
    stroke_mask: struct { rect: Box, rgb: RGB, mask: []const u16 },
    translucent_rect: struct { rect: Box, ink: Ink },
    dashed_layer: struct { rect: Box, ink: dash.Drawing, mask: []const u8 },
    unproved: ?Box,
};
const max_tiles = 4096;
const max_edge = 128;
const commands_limit = 512;

fn valid(r: Box) bool {
    return r.left < r.right and r.top < r.bottom and r.left > -8192 and r.top > -8192 and
        r.right < 8192 and r.bottom < 8192;
}

fn crop(a: Box, b: Box) ?Box {
    const overlap: Box = .{
        .left = @max(a.left, b.left),
        .top = @max(a.top, b.top),
        .right = @min(a.right, b.right),
        .bottom = @min(a.bottom, b.bottom),
    };
    return if (overlap.left < overlap.right and overlap.top < overlap.bottom) overlap else null;
}

fn rowWidth(r: Box) usize {
    return @intCast(r.right - r.left);
}

pub fn replay(tile: Box, opaque_canvas: ?RGB, source_order: []const Draw, pixels: []RGB) !void {
    if (!valid(tile) or rowWidth(tile) > max_edge or tile.bottom - tile.top > max_edge or
        pixels.len != rowWidth(tile) * @as(usize, @intCast(tile.bottom - tile.top)) or pixels.len > max_tiles or
        source_order.len > commands_limit)
        return error.UnprovedNativeTile;
    var storage: [max_tiles]RGB = undefined;
    const stage = storage[0..pixels.len];
    @memset(stage, opaque_canvas orelse return error.UnprovedNativeTile);
    for (source_order) |command| {
        const rect = switch (command) {
            .opaque_rect => |p| p.rect,
            .stroke_mask => |p| p.rect,
            .translucent_rect => |p| p.rect,
            .dashed_layer => |p| p.rect,
            .unproved => |p| p orelse return error.UnprovedNativeTile,
        };
        if (!valid(rect)) return error.UnprovedNativeTile;
        const window = crop(tile, rect) orelse continue;
        const stride = rowWidth(tile);
        // A caller supplying sampled geometry must have proved its exact
        // source viewport, not substituted a surrounding element's box.
        if (command == .stroke_mask) {
            if (rowWidth(rect) > max_edge or rect.bottom - rect.top > max_edge or
                command.stroke_mask.mask.len != rowWidth(rect) * @as(usize, @intCast(rect.bottom - rect.top)))
                return error.UnprovedNativeTile;
        }
        if (command == .dashed_layer) {
            if (rowWidth(rect) > max_edge or rect.bottom - rect.top > max_edge or
                command.dashed_layer.mask.len != rowWidth(rect) * @as(usize, @intCast(rect.bottom - rect.top)))
                return error.UnprovedNativeTile;
        }
        var y = window.top;
        while (y < window.bottom) : (y += 1) {
            var x = window.left;
            while (x < window.right) : (x += 1) {
                const at = @as(usize, @intCast(y - tile.top)) * stride + @as(usize, @intCast(x - tile.left));
                switch (command) {
                    .opaque_rect => |p| stage[at] = p.rgb,
                    .stroke_mask => |p| {
                        const offset = @as(usize, @intCast(y - rect.top)) * rowWidth(rect) + @as(usize, @intCast(x - rect.left));
                        const coverage: u32 = p.mask[offset];
                        for (&stage[at], p.rgb) |*out, foreground| {
                            const weighted = @as(u32, out.*) * (65535 - coverage) + @as(u32, foreground) * coverage;
                            out.* = @intCast((weighted + 32767) / 65535);
                        }
                    },
                    .translucent_rect => |p| stage[at] = p.ink.sample(stage[at], 65535) orelse return error.UnprovedNativeTile,
                    .dashed_layer => |p| {
                        const offset = @as(usize, @intCast(y - rect.top)) * rowWidth(rect) + @as(usize, @intCast(x - rect.left));
                        stage[at] = p.ink.over(stage[at], p.mask[offset]);
                    },
                    .unproved => return error.UnprovedNativeTile,
                }
            }
        }
    }
    @memcpy(pixels, stage);
}

test "tint consumes sampled prior glyph independently of opaque rectangle and ordering" {
    const r: Box = .{ .left = 13, .top = 7, .right = 16, .bottom = 8 };
    const g: Box = .{ .left = 14, .top = 7, .right = 16, .bottom = 8 };
    const elsewhere: Box = .{ .left = 16, .top = 7, .right = 17, .bottom = 8 };
    const tint = cascade.ColorCSSOM.resolveOpaqueSdrSourceOver("color-mix(in oklab, lab(70.687% -23.6078 -45.9483) 10%, transparent)", .{}).?;
    var target: [3]RGB = undefined;
    const glyph: Draw = .{ .stroke_mask = .{ .rect = g, .rgb = .{ 17, 43, 89 }, .mask = &.{ 65535, 32767 } } };
    const plate: Draw = .{ .translucent_rect = .{ .rect = r, .ink = tint } };
    try replay(r, @splat(255), &.{ .{ .unproved = elsewhere }, glyph, plate }, &target);
    try std.testing.expectEqualDeep([3]RGB{ .{ 230, 248, 255 }, .{ 15, 57, 106 }, .{ 122, 153, 180 } }, target);
    const resolved = target;
    try replay(r, @splat(255), &.{ plate, glyph }, &target);
    try std.testing.expectEqual(@as(RGB, .{ 17, 43, 89 }), target[1]);
    try std.testing.expectError(error.UnprovedNativeTile, replay(r, @splat(255), &.{ glyph, plate, .{ .unproved = g } }, &target));
    try std.testing.expectEqual(@as(RGB, .{ 17, 43, 89 }), target[1]);
    try std.testing.expect(!std.meta.eql(resolved, target));
}

test "ordered extended background and shifted translucent border are exact after each paint" {
    const rect: Box = .{ .left = 7, .top = 3, .right = 47, .bottom = 27 };
    const plate = cascade.ColorCSSOM.resolveOpaqueSdrSourceOver("color-mix(in oklab,lab(70.687% -23.6078 -45.9483) 10%,transparent)", .{}).?;
    const stroke = cascade.ColorCSSOM.resolveOpaqueSdrSourceOver("color-mix(in oklab,lab(80.3307% -20.2945 -31.385) 60%,transparent)", .{}).?;
    const ink = try dash.Drawing.fromColor(stroke);
    var mask: [40 * 24]u8 = undefined;
    try dash.rasterMask(40, 24, &mask);
    var paint: [40 * 24]RGB = undefined;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for ([_]u8{ 0, 1, 17, 43, 56, 71, 89, 109, 127, 175, 221, 244, 253, 255 }) |v| {
        try replay(rect, @splat(v), &.{
            .{ .translucent_rect = .{ .rect = rect, .ink = plate } },
            .{ .dashed_layer = .{ .rect = rect, .ink = ink, .mask = &mask } },
        }, &paint);
        hash.update(std.mem.sliceAsBytes(&paint));
    }
    const digest = std.fmt.bytesToHex(hash.finalResult(), .lower);
    try std.testing.expectEqualStrings("d48366012a578edc24a4533a17b676190dc00c5999349ac6530202d52cdb78bf", &digest);
}
