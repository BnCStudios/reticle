//! Test-only SVG emission through the existing pinned Burin shard primitive.
const std = @import("std");
const mesh = @import("point_border.zig");
const burin = @import("burin");
const colors = [_][3]u8{ .{ 29, 103, 221 }, .{ 160, 41, 88 }, .{ 20, 160, 64 }, .{ 176, 82, 15 } };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 6) return error.BadProbeArguments;
    const mask = try std.fmt.parseUnsigned(u4, args[1], 10);
    var sides: [4]mesh.Side = undefined;
    for (&sides, colors, args[2..], 0..) |*side, color, token, i| {
        side.* = .{
            .pixels = try std.fmt.parseUnsigned(u16, token, 10),
            .rgb = if (mask & (@as(u4, 1) << @as(u2, @intCast(i))) != 0) color else null,
        };
        if (side.pixels > 32) return error.BadProbeArguments;
    }
    const border = try mesh.make(.{ 8, 8 }, .{ .top = sides[0], .right = sides[1], .bottom = sides[2], .left = sides[3] });
    var shapes: [4]burin.instance.Instance = undefined;
    for (border.faces[0..border.count], shapes[0..border.count], 0..) |f, *shape, i| {
        shape.* = .{
            .kind = @backingInt(burin.instance.Kind.shard),
            .rect = .{ f.vertices[0][0], f.vertices[0][1], f.vertices[1][0], f.vertices[1][1] },
            .radii = .{ f.vertices[2][0], f.vertices[2][1], 0, 0 },
            .fill_rgba = .{ channel(f.rgb[0]), channel(f.rgb[1]), channel(f.rgb[2]), 1 },
            .clip_rect = .{ 0, 0, 80, 80 },
            .flags = burin.instance.Instance.FLAG_CLIP_ENABLED,
            .z_order = @intCast(i),
        };
        shape.assertValid();
    }
    var buf: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(init.io, &buf);
    try burin.svg_export.writeSvg(&writer.interface, 80, 80, .{ 1, 1, 1, 1 }, shapes[0..border.count]);
    try writer.interface.flush();
}

fn channel(n: u8) f32 {
    return @as(f32, @floatFromInt(n)) / 255.0;
}
